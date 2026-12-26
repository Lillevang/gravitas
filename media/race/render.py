"""Composes the race videos from the frames written by record.cr.

    python3 media/race/render.py frames.raw linkedin out.mp4
    python3 media/race/render.py frames.raw grid out.mp4 24

Every panel shows the same recorded simulation, advanced at the speed its
stage reached, so in the video one second is one second of that version
running.
"""

import mmap
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

from stages import FPS, FRAMES, STAGES, needed_steps, step_at

PANEL = 360
HOLD = int(FPS * 2.5)  # The last frame is held, with the summary.

BACKGROUND = (5, 8, 16)
WHITE = (255, 255, 255)
GREY = (150, 160, 180)
ACCENT = (255, 210, 128)

SANS = "/usr/share/fonts/google-noto-vf/NotoSans[wght].ttf"
MONO = "/usr/share/fonts/google-noto-vf/NotoSansMono[wght].ttf"


def font(path, size, weight="Regular"):
    face = ImageFont.truetype(path, size)
    face.set_variation_by_name(weight)
    return face


def palette():
    # The colours of the browser view: background, pale blue, white.
    colours = []
    for level in range(256):
        t = level / 255
        glow = min(1.0, t * 1.6)
        white = max(0.0, t * 1.6 - 1) / 0.6
        colours += [
            int(5 + (196 - 5) * glow + (255 - 196) * white),
            int(8 + (216 - 8) * glow + (255 - 216) * white),
            int(16 + (255 - 16) * glow),
        ]
    return colours


def rate_text(rate):
    if rate < 1:
        return f"{rate:.2f}"
    if rate < 100:
        return f"{rate:.1f}"
    return f"{rate:.0f}"


class Frames:
    def __init__(self, path):
        self.file = open(path, "rb")
        self.data = mmap.mmap(self.file.fileno(), 0, access=mmap.ACCESS_READ)
        self.index = {step: i for i, step in enumerate(needed_steps())}
        self.palette = palette()

    def panel(self, step):
        start = self.index[step] * PANEL * PANEL
        image = Image.frombytes("P", (PANEL, PANEL), self.data[start:start + PANEL * PANEL])
        image.putpalette(self.palette)
        return image.convert("RGB")


def centred(draw, x, y, text, face, fill):
    draw.text((x, y), text, font=face, fill=fill, anchor="ma")


def linkedin(frames):
    size = (1080, 1080)
    chosen = [
        ("Direct sum, 1 thread", STAGES[0][1]),
        ("First Barnes-Hut, 24 threads", STAGES[2][1]),
        ("Current version, 24 threads", STAGES[8][1]),
    ]
    top = 270

    def base(title, subtitle, title_fill):
        image = Image.new("RGB", size, BACKGROUND)
        draw = ImageDraw.Draw(image)

        centred(draw, 540, 60, title, font(SANS, 54, "Bold"), title_fill)
        for i, line in enumerate(subtitle):
            centred(draw, 540, 145 + 38 * i, line, font(SANS, 27), GREY)

        for column, (name, rate) in enumerate(chosen):
            x = column * PANEL + PANEL // 2
            centred(draw, x, top + PANEL + 24, name, font(SANS, 23, "SemiBold"), WHITE)
            centred(draw, x, top + PANEL + 66, rate_text(rate), font(SANS, 84, "Bold"), ACCENT)
            centred(draw, x, top + PANEL + 176, "steps per second", font(SANS, 22), GREY)

        centred(draw, 540, 1020, "Gravitas: an N-body simulation in Crystal, on a 12-core laptop",
                font(SANS, 22), GREY)
        return image

    running = base(
        "100,000 bodies under gravity",
        ["The same simulation at the speed", "three versions of the code reached"],
        WHITE,
    )
    slowest, fastest = chosen[0][1], chosen[-1][1]
    finished = base(
        f"From {rate_text(slowest)} to {rate_text(fastest)} steps per second",
        [f"About {round(fastest / slowest, -2):,.0f} times faster", "on the same hardware"],
        ACCENT,
    )
    counter = font(MONO, 34, "Medium")

    for frame in range(FRAMES + HOLD):
        moment = min(frame, FRAMES - 1)
        image = (running if frame < FRAMES else finished).copy()
        draw = ImageDraw.Draw(image)

        for column, (_, rate) in enumerate(chosen):
            step = step_at(rate, moment)
            image.paste(frames.panel(step), (column * PANEL, top))
            centred(draw, column * PANEL + PANEL // 2, top + PANEL + 222,
                    f"step {step:,}", counter, WHITE)

        yield image


def grid(frames):
    header = 118
    label = 84
    size = (1080, header + 3 * (PANEL + label))

    base = Image.new("RGB", size, BACKGROUND)
    draw = ImageDraw.Draw(base)

    centred(draw, 540, 22, "100,000 bodies under gravity", font(SANS, 40, "Bold"), WHITE)
    centred(draw, 540, 76, "The same simulation at the speed each version of the code reached",
            font(SANS, 22), GREY)

    for i, (name, rate) in enumerate(STAGES):
        x = (i % 3) * PANEL + PANEL // 2
        y = header + (i // 3) * (PANEL + label) + PANEL
        centred(draw, x, y + 8, name, font(SANS, 20, "SemiBold"), WHITE)

    detail = font(MONO, 19, "Medium")

    for frame in range(FRAMES + HOLD):
        moment = min(frame, FRAMES - 1)
        image = base.copy()
        draw = ImageDraw.Draw(image)

        for i, (_, rate) in enumerate(STAGES):
            step = step_at(rate, moment)
            x = (i % 3) * PANEL
            y = header + (i // 3) * (PANEL + label)

            image.paste(frames.panel(step), (x, y))
            centred(draw, x + PANEL // 2, y + PANEL + 40,
                    f"{rate_text(rate)} steps/s   step {step:,}", detail, ACCENT)

        yield image


def main():
    source, layout, output = sys.argv[1:4]
    # Lower is better and larger. The scattered points compress badly.
    quality = sys.argv[4] if len(sys.argv) > 4 else "18"
    images = {"linkedin": linkedin, "grid": grid}[layout](Frames(source))

    first = next(images)
    width, height = first.size

    encoder = subprocess.Popen(
        ["ffmpeg", "-loglevel", "error", "-y",
         "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{width}x{height}", "-r", str(FPS), "-i", "-",
         "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", quality, "-movflags", "+faststart", output],
        stdin=subprocess.PIPE,
    )

    encoder.stdin.write(first.tobytes())
    for image in images:
        encoder.stdin.write(image.tobytes())

    encoder.stdin.close()
    encoder.wait()


if __name__ == "__main__":
    main()
