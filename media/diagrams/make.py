"""Draws the diagrams for the write-up as SVG files next to this script.

Numbers come from BENCHMARK.md (sections 4 and 27) and from lscpu on the
laptop. Convert to PNG with:

    magick -density 192 name.svg name.png
"""

import os

BG = "#f9f8f4"
PANEL = "#f2f0eb"
LINE = "#e2dfd7"
DARK = "#28241f"
INK = "#1f1b16"
MUTED = "#6b665e"
FAINT = "#a39e94"
TEAL_FILL = "#ecf7f4"
TEAL_LINE = "#7fd1c0"
TEAL_INK = "#1c6b5c"
TEAL_BAR = "#2f9e88"
SANS = "Inter, sans-serif"
MONO = "JetBrainsMono Nerd Font, JetBrains Mono, Adwaita Mono, monospace"

HERE = os.path.dirname(os.path.abspath(__file__))


class Svg:
    def __init__(self, width, height):
        self.width, self.height = width, height
        self.parts = [f'<rect width="{width}" height="{height}" fill="{BG}"/>']

    def rect(self, x, y, w, h, fill, stroke=None, r=8):
        s = f' stroke="{stroke}" stroke-width="1"' if stroke else ""
        self.parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{s}/>')

    def text(self, x, y, value, size=13, fill=INK, font=SANS, anchor="start", weight=400, spacing=0):
        value = value.replace("&", "&amp;").replace("<", "&lt;")
        sp = f' letter-spacing="{spacing}"' if spacing else ""
        self.parts.append(
            f'<text x="{x}" y="{y}" font-family="{font}" font-size="{size}" fill="{fill}" '
            f'text-anchor="{anchor}" font-weight="{weight}"{sp}>{value}</text>'
        )

    def label(self, x, y, value, fill=MUTED, anchor="start"):
        self.text(x, y, value.upper(), 10.5, fill, MONO, anchor, 400, 2)

    def line(self, x1, y1, x2, y2, stroke=FAINT, width=1.2, arrow=False, dash=None):
        end = ' marker-end="url(#arrow)"' if arrow else ""
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.parts.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{stroke}" stroke-width="{width}"{end}{d}/>')

    def path(self, d, stroke=FAINT, width=1.2, arrow=False):
        end = ' marker-end="url(#arrow)"' if arrow else ""
        self.parts.append(f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{width}"{end}/>')

    def save(self, name):
        head = (
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.width}" height="{self.height}" '
            f'viewBox="0 0 {self.width} {self.height}">'
            f'<defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
            f'orient="auto-start-reverse"><path d="M0,1 L9,5 L0,9 z" fill="{MUTED}"/></marker></defs>'
        )
        with open(os.path.join(HERE, name + ".svg"), "w") as f:
            f.write(head + "".join(self.parts) + "</svg>")


def cpu_topology():
    s = Svg(920, 372)

    def core(x, y, w, number, first, second, dark):
        fill, ink, sub = (DARK, "#ffffff", "#b9b3a8") if dark else (TEAL_FILL, INK, TEAL_INK)
        s.rect(x, y, w, 78, fill, None if dark else TEAL_LINE, 9)
        s.text(x + 14, y + 26, f"core {number}", 14, ink, weight=500)
        chip = (w - 28 - 8) / 2
        for i, cpu in enumerate((first, second)):
            cx = x + 14 + i * (chip + 8)
            s.rect(cx, y + 40, chip, 24, "#3a352e" if dark else "#ffffff", None if dark else TEAL_LINE, 5)
            s.text(cx + chip / 2, y + 56, str(cpu), 11, sub if dark else TEAL_INK, MONO, "middle")

    # Zen 5
    s.rect(24, 24, 322, 284, PANEL, LINE, 14)
    s.label(44, 54, "Zen 5 · 4 cores · up to 5.16 GHz")
    for i in range(4):
        core(44 + (i % 2) * 146, 72 + (i // 2) * 90, 136, i, i, i + 12, True)
    s.rect(44, 256, 282, 34, "#ffffff", LINE, 7)
    s.text(185, 277.5, "16 MB of L3 cache, shared by these four", 12, MUTED, anchor="middle")

    # Zen 5c
    s.rect(366, 24, 530, 284, PANEL, LINE, 14)
    s.label(386, 54, "Zen 5c · 8 cores · up to 3.29 GHz")
    for i in range(8):
        core(386 + (i % 4) * 124, 72 + (i // 4) * 90, 116, i + 4, i + 4, i + 16, False)
    s.rect(386, 256, 490, 34, "#ffffff", LINE, 7)
    s.text(631, 277.5, "8 MB of L3 cache, shared by these eight", 12, MUTED, anchor="middle")

    s.text(24, 340, "The numbers inside a core are the two CPUs Linux shows for its two hardware threads. Every core has its own 1 MB of L2 cache.", 12.5, MUTED)
    s.save("gravitas-01-cpu-topology")


def flat_tree():
    s = Svg(920, 360)
    s.rect(24, 24, 872, 312, PANEL, LINE, 14)

    # nodes
    s.label(44, 54, "Nodes · 64 bytes each · the four children of a node sit side by side")
    x0, y0, w, h = 44, 70, 46, 40
    names = ["root", "NW", "NE", "SW", "SE", "", "", "", "", "", "", "", "", "…"]
    kinds = ["d", "d", "l", "d", "l", "l", "l", "l", "l", "l", "l", "l", "l", "n"]
    for i, (name, kind) in enumerate(zip(names, kinds)):
        x = x0 + i * (w + 6) + (10 if i > 0 else 0) + (10 if i > 4 else 0) + (10 if i > 8 else 0)
        if kind == "n":
            s.text(x + 8, y0 + 25, "…", 16, MUTED)
            continue
        dark = kind == "d"
        s.rect(x, y0, w, h, DARK if dark else TEAL_FILL, None if dark else TEAL_LINE, 6)
        s.text(x + w / 2, y0 + 25, name or "leaf", 11, "#ffffff" if dark else TEAL_INK, MONO, "middle")
    def under(first, last, name):
        def left(i):
            return x0 + i * (w + 6) + (10 if i > 0 else 0) + (10 if i > 4 else 0) + (10 if i > 8 else 0)
        a, b = left(first), left(last) + w
        s.path(f"M {a} {y0 + h + 6} L {a} {y0 + h + 12} L {b} {y0 + h + 12} L {b} {y0 + h + 6}", MUTED, 1)
        s.text((a + b) / 2, y0 + h + 27, name, 11, MUTED, MONO, "middle")

    under(1, 4, "children of root")
    under(5, 8, "children of NW")
    under(9, 12, "children of SW")
    s.text(44, 164, "A node stores where its first child is. Dark nodes have children, the others are leaves.", 12, MUTED)

    # bodies
    s.label(44, 212, "Bodies · 32 bytes each · sorted so that each leaf owns one run")
    bx, by, bw, bh = 44, 228, 22, 34
    runs = [("leaf", 7), ("leaf", 5), ("leaf", 8), ("leaf", 6), ("leaf", 7)]
    x = bx
    for run, (name, count) in enumerate(runs):
        start = x
        for _ in range(count):
            s.rect(x, by, bw - 3, bh, "#ffffff", TEAL_LINE if run % 2 == 0 else FAINT, 4)
            x += bw
        s.path(f"M {start} {by + bh + 8} L {start} {by + bh + 14} L {x - 3} {by + bh + 14} L {x - 3} {by + bh + 8}", MUTED, 1)
        s.text((start + x - 3) / 2, by + bh + 30, f"{name}: {count} bodies", 11, MUTED, MONO, "middle")
        x += 10
    s.text(x + 2, by + 22, "…", 16, MUTED)
    s.text(44, 320, "A leaf stores the start and length of its run, so reading a leaf's bodies is one walk through neighbouring memory.", 12, MUTED)
    s.save("gravitas-02-flat-tree")


def walk_per_leaf():
    s = Svg(920, 360)

    def box(x, y, w, h, title, sub, dark=False, teal=False):
        fill = DARK if dark else (TEAL_FILL if teal else "#ffffff")
        s.rect(x, y, w, h, fill, None if dark else (TEAL_LINE if teal else LINE), 9)
        s.text(x + 14, y + (26 if sub or h > 60 else h / 2 + 5), title, 14, "#ffffff" if dark else INK, weight=500)
        for i, line in enumerate(sub):
            s.text(x + 14, y + 46 + i * 16, line, 12, "#b9b3a8" if dark else (TEAL_INK if teal else MUTED))

    def dots(x, y):
        for i in range(16):
            s.parts.append(f'<circle cx="{x + (i % 8) * 14}" cy="{y + (i // 8) * 14}" r="4" fill="{TEAL_BAR}"/>')

    # before
    s.rect(24, 24, 360, 312, PANEL, LINE, 14)
    s.label(44, 54, "Before · one walk per body")
    box(44, 72, 320, 70, "A leaf with 16 bodies", [])
    dots(64, 112)
    s.line(204, 142, 204, 168, MUTED, 1.2, True)
    box(44, 172, 320, 66, "16 walks down the tree", ["nearly the same nodes each time"], dark=True)
    s.line(204, 238, 204, 262, MUTED, 1.2, True)
    box(44, 266, 320, 52, "Each walk adds up forces as it goes", [])

    # after
    s.rect(404, 24, 492, 312, PANEL, LINE, 14)
    s.label(424, 54, "After · one walk per leaf")
    box(424, 72, 452, 70, "A leaf with 16 bodies", [])
    dots(444, 112)
    s.text(580, 118, "and the rectangle around them", 12, MUTED)
    s.line(650, 142, 650, 168, MUTED, 1.2, True)
    box(424, 172, 452, 66, "1 walk down the tree", ["writes down everything that acts on the leaf: 282 entries on average"], dark=True)
    s.line(650, 238, 650, 262, MUTED, 1.2, True)
    box(424, 266, 452, 52, "16 sums over the same list, in a vector loop", [], teal=True)
    s.save("gravitas-03-walk-per-leaf")


def stages():
    rows = [
        ("Direct sum, 1 thread", 0.038, "0.04"),
        ("Direct sum, 24 threads", 0.29, "0.29"),
        ("First Barnes-Hut", 10.69, "10.7"),
        ("Flat tree", 21.14, "21.1"),
        ("Tree-order traversal", 27.19, "27.2"),
        ("Packed bodies, iterative walk", 45.81, "45.8"),
        ("Opening test on leaves, vector loop", 74.75, "74.8"),
        ("One tree walk per leaf", 122.91, "123"),
        ("32-bit factor, fewer wake-ups", 139.9, "140"),
    ]
    s = Svg(920, 96 + len(rows) * 34 + 40)
    s.rect(24, 24, 872, 48 + len(rows) * 34 + 40, PANEL, LINE, 14)
    s.label(44, 54, "Timesteps per second · 100,000 bodies · 24 threads unless stated")
    left, scale = 300, 520 / 150
    for tick in (0, 50, 100, 150):
        x = left + tick * scale
        s.line(x, 70, x, 78 + len(rows) * 34, LINE, 1)
        s.text(x, 96 + len(rows) * 34, str(tick), 11, MUTED, MONO, "middle")
    for i, (name, value, shown) in enumerate(rows):
        y = 78 + i * 34
        s.text(left - 14, y + 17, name, 12.5, INK, anchor="end")
        w = max(value * scale, 2)
        s.rect(left, y + 3, w, 20, DARK if i < len(rows) - 1 else TEAL_BAR, None, 3)
        s.text(left + w + 8, y + 17.5, shown, 12, INK, MONO)
    s.save("gravitas-04-stages")


def wake_ups():
    rows = [(8, 308, "1.00"), (12, 525, "1.07"), (16, 824, "1.22"), (20, 1237, "1.87"), (24, 1889, "2.24")]
    s = Svg(920, 400)
    s.rect(24, 24, 872, 352, PANEL, LINE, 14)
    s.label(44, 54, "Times a thread went to sleep, per timestep · 100,000 bodies")
    base, top, scale = 300, 84, 216 / 2000
    for tick in (0, 500, 1000, 1500, 2000):
        y = base - tick * scale
        s.line(96, y, 872, y, LINE, 1)
        s.text(86, y + 4, f"{tick:,}", 11, MUTED, MONO, "end")
    for i, (workers, count, build) in enumerate(rows):
        x = 130 + i * 112
        h = count * scale
        s.rect(x, base - h, 64, h, DARK, None, 3)
        s.text(x + 32, base - h - 8, f"{count:,}", 12, INK, MONO, "middle")
        s.text(x + 32, base + 20, f"{workers} workers", 12.5, INK, anchor="middle")
        s.text(x + 32, base + 38, f"tree in {build} ms", 11, MUTED, MONO, "middle")
    x = 130 + 5 * 112 + 30
    s.line(x - 28, top, x - 28, base + 44, LINE, 1, dash="3 4")
    h = 372 * scale
    s.rect(x, base - h, 64, h, TEAL_BAR, None, 3)
    s.text(x + 32, base - h - 8, "372", 12, TEAL_INK, MONO, "middle")
    s.text(x + 32, base + 20, "24 workers", 12.5, INK, anchor="middle")
    s.text(x + 32, base + 38, "tree in 1.65 ms", 11, TEAL_INK, MONO, "middle")
    s.text(x + 32, base + 56, "after the change", 11.5, TEAL_INK, anchor="middle")
    s.save("gravitas-05-wake-ups")


def quadtree():
    """A real quadtree over a small disc of bodies, and one body's walk.

    Left: the squares the tree ends up with, at most 4 bodies each. Right:
    what one body sees at theta = 0.5, with the opening test applied to
    leaves as well, as the flat implementation does: squares taken as one
    mass each, and the bodies of the leaves that were too close for that.
    """
    import math
    import random

    rng = random.Random(7)
    capacity, theta = 4, 0.5
    bodies = []
    while len(bodies) < 600:
        r = 0.96 * rng.random() ** 0.8
        a = rng.uniform(0, 2 * math.pi)
        bodies.append((0.5 + 0.5 * r * math.cos(a), 0.5 + 0.5 * r * math.sin(a)))

    empty = []

    def build(x, y, size, members):
        node = {"x": x, "y": y, "size": size, "members": members, "children": []}
        node["cx"] = sum(bodies[i][0] for i in members) / len(members)
        node["cy"] = sum(bodies[i][1] for i in members) / len(members)
        if len(members) > capacity:
            half = size / 2
            for qy in (0, 1):
                for qx in (0, 1):
                    inside = [
                        i for i in members
                        if (bodies[i][0] >= x + half) == bool(qx) and (bodies[i][1] >= y + half) == bool(qy)
                    ]
                    if not inside:
                        empty.append({"x": x + qx * half, "y": y + qy * half, "size": half})
                    else:
                        node["children"].append(build(x + qx * half, y + qy * half, half, inside))
        return node

    root = build(0.0, 0.0, 1.0, list(range(len(bodies))))

    def leaves(node):
        if not node["children"]:
            yield node
        for child in node["children"]:
            yield from leaves(child)

    # The body furthest to the lower right of the centre that is still in the
    # dense part, so both near and far squares show.
    target = min(range(len(bodies)), key=lambda i: (bodies[i][0] - 0.66) ** 2 + (bodies[i][1] - 0.62) ** 2)
    tx, ty = bodies[target]
    accepted, direct = [], []

    def walk(node):
        dx, dy = node["cx"] - tx, node["cy"] - ty
        inside = node["x"] <= tx < node["x"] + node["size"] and node["y"] <= ty < node["y"] + node["size"]
        if node["size"] ** 2 < theta ** 2 * (dx * dx + dy * dy) and not inside:
            accepted.append(node)
        elif not node["children"]:
            direct.extend(i for i in node["members"] if i != target)
        else:
            for child in node["children"]:
                walk(child)

    walk(root)

    side = 372
    s = Svg(920, 500)

    def panel(px, title):
        s.rect(px, 24, 426, 452, PANEL, LINE, 14)
        s.label(px + 20, 54, title)
        s.rect(px + 27, 72, side, side, "#ffffff", LINE, 4)
        return px + 27, 72

    def square(ox, oy, node, fill, stroke, width=0.7):
        s.parts.append(
            f'<rect x="{ox + node["x"] * side:.1f}" y="{oy + node["y"] * side:.1f}" '
            f'width="{node["size"] * side:.1f}" height="{node["size"] * side:.1f}" '
            f'fill="{fill}" stroke="{stroke}" stroke-width="{width}"/>'
        )

    def dot(ox, oy, x, y, r, fill):
        s.parts.append(f'<circle cx="{ox + x * side:.1f}" cy="{oy + y * side:.1f}" r="{r}" fill="{fill}"/>')

    ox, oy = panel(24, "The tree · at most 4 bodies per square")
    count = 0
    for leaf in leaves(root):
        square(ox, oy, leaf, "none", FAINT)
        count += 1
    for cell in empty:
        square(ox, oy, cell, "none", FAINT)
    for x, y in bodies:
        dot(ox, oy, x, y, 1.5, DARK)
    s.text(ox, oy + side + 22, f"{len(bodies)} bodies in {count} squares. Dense regions get small squares.", 12, MUTED)

    ox, oy = panel(470, "What one body sums · theta = 0.5")
    for x, y in bodies:
        dot(ox, oy, x, y, 1.3, "#d5d1c8")
    for node in accepted:
        square(ox, oy, node, TEAL_FILL, TEAL_LINE, 0.9)
    for node in accepted:
        dot(ox, oy, node["cx"], node["cy"], 3.2, TEAL_BAR)
    for i in direct:
        dot(ox, oy, bodies[i][0], bodies[i][1], 2.0, DARK)
    s.parts.append(
        f'<circle cx="{ox + tx * side:.1f}" cy="{oy + ty * side:.1f}" r="5" fill="#ffffff" stroke="{DARK}" stroke-width="2"/>'
    )
    s.text(
        ox, oy + side + 22,
        f"{len(accepted)} squares as one mass and {len(direct)} bodies one by one, not {len(bodies) - 1}.",
        12, MUTED,
    )
    s.save("gravitas-06-quadtree")


def view_pipeline():
    """How a frame gets from the simulation to the screen.

    The three pictures are made from frames written by media/race/record.cr
    (360 by 360 bytes each), with the same arithmetic as the shaders in
    public/index.html. Set GRAVITAS_FRAMES to that file; without it this
    diagram is skipped.
    """
    import base64
    import io

    from PIL import Image

    path = os.environ.get("GRAVITAS_FRAMES")
    if not path or not os.path.exists(path):
        print("view_pipeline: GRAVITAS_FRAMES not set, skipped")
        return

    size, frames = 360, 14
    with open(path, "rb") as f:
        f.seek(-frames * size * size, os.SEEK_END)
        data = f.read()

    trail = [0.0] * (size * size)
    density = b""
    for n in range(frames):
        density = data[n * size * size:(n + 1) * size * size]
        trail = [max(max(t * 0.85 - 2.0, 0.0), d) for t, d in zip(trail, density)]

    def grey(values):
        image = Image.new("RGB", (size, size))
        image.putdata([(5 + int(v * 235 / 255), 8 + int(v * 232 / 255), 16 + int(v * 224 / 255)) for v in values])
        return image

    def coloured(values):
        pixels = []
        for v in values:
            t = v / 255
            glow = min(1.0, t * 1.6)
            white = max(0.0, t * 1.6 - 1.0) / 0.6
            pixels.append((
                int(5 + (196 - 5) * glow + (255 - 196) * white),
                int(8 + (216 - 8) * glow + (255 - 216) * white),
                int(16 + (255 - 16) * glow),
            ))
        image = Image.new("RGB", (size, size))
        image.putdata(pixels)
        return image

    def embed(image):
        crop = image.crop((60, 60, 300, 300))
        buffer = io.BytesIO()
        crop.save(buffer, "PNG")
        return "data:image/png;base64," + base64.b64encode(buffer.getvalue()).decode()

    s = Svg(920, 560)

    # the server
    s.rect(24, 24, 872, 132, PANEL, LINE, 14)
    s.label(44, 54, "Crystal · one binary")
    s.rect(44, 72, 300, 64, DARK, None, 9)
    s.text(58, 98, "Simulation thread", 14, "#ffffff", weight=500)
    s.text(58, 118, "takes timesteps as fast as it can", 12, "#b9b3a8")
    s.line(344, 104, 392, 104, MUTED, 1.2, True)
    s.rect(396, 72, 480, 64, "#ffffff", LINE, 9)
    s.text(410, 98, "HTTP server", 14, INK, weight=500)
    s.text(410, 118, "answers GET /positions between two timesteps: 800 KB of 32-bit floats", 12, MUTED)

    s.line(636, 136, 636, 184, MUTED, 1.2, True)
    s.text(648, 166, "once per frame drawn", 12, MUTED)

    # the page
    s.rect(24, 188, 872, 348, PANEL, LINE, 14)
    s.label(44, 218, "Browser · three passes on the graphics card")
    titles = [
        ("1. Density", "every body adds light to its pixel", grey(density)),
        ("2. Trail", "the last trail, faded, or the density", grey(trail)),
        ("3. Colour", "brightness becomes blue and white", coloured(trail)),
    ]
    for i, (title, sub, image) in enumerate(titles):
        x = 44 + i * 292
        s.parts.append(
            f'<image x="{x}" y="236" width="240" height="240" href="{embed(image)}" '
            f'xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="{embed(image)}"/>'
        )
        s.text(x, 500, title, 14, INK, weight=500)
        s.text(x, 519, sub, 12, MUTED)
        if i < 2:
            s.line(x + 248, 356, x + 284, 356, MUTED, 1.2, True)
    s.save("gravitas-07-view-pipeline")


if __name__ == "__main__":
    cpu_topology()
    flat_tree()
    walk_per_leaf()
    stages()
    wake_ups()
    quadtree()
    view_pipeline()
