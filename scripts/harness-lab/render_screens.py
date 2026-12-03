#!/usr/bin/env python3
"""The proof renderer of the harness lab (card 747): a tmux pane's capture (`capture-pane -e -p`: text + SGR colours)
drawn as a PNG in DejaVu Sans Mono, and a run's frames stitched into one GIF. Runs in the lab image (python3-pil,
fonts-dejavu-core); no network.

  render_screens.py png <capture.ansi> <out.png> [title]
  render_screens.py gif <out.gif> <ms per frame> <frame.png>...
  render_screens.py pair <out.png> <title> <left.ansi> <left title> <right.ansi> <right title>
"""
import re
import sys

from PIL import Image, ImageDraw, ImageFont

FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"
SIZE = 14
BG = (24, 24, 27)
FG = (220, 220, 220)
TITLE_BG = (45, 45, 52)
BASE16 = [(0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16), (36, 114, 200), (188, 63, 188), (17, 168, 205),
          (229, 229, 229), (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67), (59, 142, 234),
          (214, 112, 214), (41, 184, 219), (255, 255, 255)]
SGR = re.compile(r"\x1b\[([0-9;:]*)m")
OTHER = re.compile(r"\x1b(?:\[[0-9;?]*[A-Za-ln-z]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[()][A-Z0-9])")


def xterm(n):
    if n < 16:
        return BASE16[n]
    if n < 232:
        n -= 16
        steps = [0, 95, 135, 175, 215, 255]
        return (steps[n // 36], steps[(n // 6) % 6], steps[n % 6])
    v = 8 + (n - 232) * 10
    return (v, v, v)


def apply(codes, st):
    nums = [int(c) if c.isdigit() else 0 for c in re.split(r"[;:]", codes)] if codes else [0]
    i = 0
    while i < len(nums):
        c = nums[i]
        if c == 0:
            st.update(fg=None, bg=None, bold=False, rev=False, dim=False)
        elif c == 1:
            st["bold"] = True
        elif c == 2:
            st["dim"] = True
        elif c == 7:
            st["rev"] = True
        elif c in (22,):
            st["bold"] = st["dim"] = False
        elif c == 27:
            st["rev"] = False
        elif 30 <= c <= 37:
            st["fg"] = BASE16[c - 30]
        elif 90 <= c <= 97:
            st["fg"] = BASE16[c - 90 + 8]
        elif 40 <= c <= 47:
            st["bg"] = BASE16[c - 40]
        elif 100 <= c <= 107:
            st["bg"] = BASE16[c - 100 + 8]
        elif c == 39:
            st["fg"] = None
        elif c == 49:
            st["bg"] = None
        elif c in (38, 48) and i + 1 < len(nums):
            key = "fg" if c == 38 else "bg"
            if nums[i + 1] == 5 and i + 2 < len(nums):
                st[key] = xterm(nums[i + 2])
                i += 2
            elif nums[i + 1] == 2 and i + 4 < len(nums):
                st[key] = tuple(nums[i + 2:i + 5])
                i += 4
        i += 1


def cells(text):
    """→ rows of [(char, fg, bg, bold)]"""
    st = {"fg": None, "bg": None, "bold": False, "rev": False, "dim": False}
    rows = []
    for line in text.replace("\r", "").split("\n"):
        row = []
        pos = 0
        for m in SGR.finditer(line):
            row += plain(OTHER.sub("", line[pos:m.start()]), st)
            apply(m.group(1), st)
            pos = m.end()
        row += plain(OTHER.sub("", line[pos:]), st)
        rows.append(row)
    while rows and not rows[-1]:
        rows.pop()
    return rows


def plain(s, st):
    fg = st["fg"] or FG
    bg = st["bg"]
    if st["dim"]:
        fg = tuple(int(v * 0.6 + b * 0.4) for v, b in zip(fg, BG))
    if st["rev"]:
        fg, bg = (bg or BG), fg
    return [(ch, fg, bg, st["bold"]) for ch in s]


def draw(text, title=None, width_cells=None):
    font = ImageFont.truetype(FONT, SIZE)
    bold = ImageFont.truetype(BOLD, SIZE)
    cw = int(round(font.getlength("M")))
    ch = SIZE + 4
    rows = cells(text)
    cols = width_cells or max([len(r) for r in rows] + [40])
    top = ch + 8 if title else 0
    img = Image.new("RGB", (cols * cw + 16, top + max(len(rows), 1) * ch + 16), BG)
    d = ImageDraw.Draw(img)
    if title:
        d.rectangle([0, 0, img.width, top - 4], fill=TITLE_BG)
        d.text((8, 4), title, font=bold, fill=(255, 255, 255))
    for y, row in enumerate(rows):
        for x, (c, fg, bg, b) in enumerate(row[:cols]):
            px, py = 8 + x * cw, top + 8 + y * ch
            if bg:
                d.rectangle([px, py, px + cw, py + ch], fill=bg)
            if c != " ":
                d.text((px, py), c, font=bold if b else font, fill=fg)
    return img


def side_by_side(left, right):
    img = Image.new("RGB", (left.width + right.width + 6, max(left.height, right.height)), (70, 70, 80))
    img.paste(left, (0, 0))
    img.paste(right, (left.width + 6, 0))
    return img


def gif(out, ms, frames):
    imgs = [Image.open(f).convert("RGB") for f in frames]
    w = max(i.width for i in imgs)
    h = max(i.height for i in imgs)
    canvas = []
    for i in imgs:
        c = Image.new("RGB", (w, h), BG)
        c.paste(i, (0, 0))
        canvas.append(c.convert("P", palette=Image.ADAPTIVE, colors=128))
    canvas[0].save(out, save_all=True, append_images=canvas[1:], duration=ms, loop=0, optimize=True)


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def main(argv):
    if argv[0] == "png":
        draw(read(argv[1]), argv[3] if len(argv) > 3 else None).save(argv[2])
    elif argv[0] == "gif":
        gif(argv[1], int(argv[2]), argv[3:])
    elif argv[0] == "pair":
        out, title, la, lt, ra, rt = argv[1:7]
        pair = side_by_side(draw(read(la), lt, 120), draw(read(ra), rt, 120))
        head = Image.new("RGB", (pair.width, 30), (90, 60, 160))
        ImageDraw.Draw(head).text((10, 6), title, font=ImageFont.truetype(BOLD, 15), fill=(255, 255, 255))
        img = Image.new("RGB", (pair.width, pair.height + 30), BG)
        img.paste(head, (0, 0))
        img.paste(pair, (0, 30))
        img.save(out)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
