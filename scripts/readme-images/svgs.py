#!/usr/bin/env python3
"""The README SVGs of busyyaks and of the kanban module. The diagrams take the look of the article "How I reached 100
quality PRs a day with an agents kanban" (a light paper plate with a hairline border, ink text, a maroon accent for the
agent side) and read on GitHub's light and dark themes because they carry that plate. The module's logo is a
transparent Light + Dark pair, swapped by the README's <picture> (prefers-color-scheme), like busyyaks's own
public/static/logo-{light,dark}.svg. Every file is self-contained — no external font, variable or script (GitHub
sanitises SVGs); only the hero carries CSS, its animation.

    docker run --rm -u "$(id -u):$(id -g)" -v "$PWD":/w -v <module checkout>:/module -w /w python:3.13-slim \
        python scripts/readme-images/svgs.py /module [<article page.html>]

writes docs/images/architecture.svg (How it works), docs/images/hero-{,phone-}{light,dark}.svg (the README's
animated hero, desktop and phone; the files here with CSS: keyframes a browser runs inside an <img>) and
/module/docs/images/logo-{light,dark}.svg (the module's: the busyyaks logo beside a kanban glyph and the words "kanban
module"). With the article's saved HTML
also docs/images/agency.svg: its agency-structure figure (svg aria-labelledby="org-w"), its classes resolved to the
article's colours.
"""
import os
import re
import sys

# the article's palette (its :root custom properties)
PAPER = "#fbfaf9"  # --paper-light: the plate
RULE = "#ded7d6"  # --rule: the plate's border, human boxes
INK = "#191416"  # --ink
INK_SOFT = "#453e40"  # --ink-soft
INK_FAINT = "#6d6567"  # --ink-faint
ACCENT = "#7a2733"  # --accent
FONT = "Outfit, Futura, 'Century Gothic', 'Segoe UI', Helvetica, Arial, sans-serif"
# the article's diagram classes → presentation attributes
CLASSES = {
    "fill-strong": 'fill="#191416"',
    "fill-body": 'fill="#191416"',
    "fill-muted": 'fill="#453e40"',
    "fill-dim": 'fill="#6d6567"',
    "fill-accent": 'fill="#7a2733"',
    "fill-amber": 'fill="#a06c14"',
    "fill-bg": 'fill="#f6f4f3"',
    "fill-surface": 'fill="#14294d" fill-opacity=".045"',
    "fill-accent-tint": 'fill="#7a2733" fill-opacity=".1"',
    "fill-accent-tint-strong": 'fill="#7a2733" fill-opacity=".17"',
    "fill-muted-tint": 'fill="#5b6a80" fill-opacity=".1"',
    "stroke-accent": 'stroke="#7a2733"',
    "stroke-amber": 'stroke="#a06c14"',
    "stroke-bg": 'stroke="#f6f4f3"',
    "stroke-rule": 'stroke="#ded7d6"',
    "stroke-rule-faint": 'stroke="#5b6a80" stroke-opacity=".13"',
    "stroke-rule-soft": 'stroke="#eae4e3"',
    "stroke-muted-rule": 'stroke="#5b6a80" stroke-opacity=".26"',
}
# busyyaks's palette (scripts/logo/build.py SKINS): ink, accent per skin; the logos stay in the brand's colours
SKINS = {"light": ("#16181D", "#C2410C"), "dark": ("#ECEEF2", "#FF8A3D")}
LOGO_FONT = "Inter, 'Segoe UI', Helvetica, Arial, sans-serif"  # busyyaks's UI type, as its wordmark


def plate(w, h, body, label, title=None):
    t = f"<title>{title}</title>" if title else ""
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" '
        f'aria-label="{label}" font-family="{FONT}">{t}'
        f'<rect x=".5" y=".5" width="{w - 1}" height="{h - 1}" rx="10" fill="{PAPER}" stroke="{RULE}"/>{body}</svg>\n'
    )


def busyyaks_logo(checkout, skin):
    with open(os.path.join(checkout, "public/static", f"logo-{skin}.svg")) as f:
        svg = f.read().strip()
    m = re.match(r'<svg [^>]*viewBox="([^"]+)"[^>]*>', svg)
    if not m:
        sys.exit(f"svgs.py: no viewBox in public/static/logo-{skin}.svg")
    return m.group(1), svg[m.end():-len("</svg>")]


def kanban_glyph(ink, accent):
    """Three columns (outlined), cards in the accent: 2, 3 and 1 of them."""
    out = []
    for i, n in enumerate((2, 3, 1)):
        x = i * 60
        out.append(f'<rect x="{x}" y="0" width="52" height="150" rx="10" fill="none" stroke="{ink}" stroke-width="5"/>')
        for j in range(n):
            out.append(f'<rect x="{x + 9}" y="{12 + j * 32}" width="34" height="23" rx="5" fill="{accent}"/>')
    return "".join(out)


def module_logo(checkout, skin):
    """Transparent, in the skin's ink and accent: the README swaps Light and Dark with <picture>."""
    ink, accent = SKINS[skin]
    vb, inner = busyyaks_logo(checkout, skin)
    w, h = 1250, 230
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" '
        f'aria-label="busyyaks kanban module">'
        f'<svg x="0" y="0" width="680" height="{h}" viewBox="{vb}" preserveAspectRatio="xMinYMid meet">{inner}</svg>'
        f'<g transform="translate(712 42)">{kanban_glyph(ink, accent)}</g>'
        f'<text x="912" y="118" font-family="{LOGO_FONT}" font-size="76" font-weight="700" fill="{ink}">kanban</text>'
        f'<text x="914" y="180" font-family="{LOGO_FONT}" font-size="54" font-weight="600" fill="{accent}">module</text>'
        "</svg>\n"
    )


def agency(page):
    html = open(page).read()
    i = html.index('aria-labelledby="org-w"')
    a = html.rfind("<svg", 0, i)
    svg = html[a:html.index("</svg>", i) + len("</svg>")]
    m = re.match(r'<svg [^>]*viewBox="0 0 (\d+) (\d+)"[^>]*>', svg)
    if not m:
        sys.exit("svgs.py: the agency figure has no 0 0 w h viewBox")
    w, h = int(m.group(1)), int(m.group(2))
    inner = svg[m.end():-len("</svg>")]

    def attrs(mm):
        out = []
        for c in mm.group(1).split():
            if c not in CLASSES:
                sys.exit(f"svgs.py: the agency figure uses class {c}, which has no colour here")
            out.append(CLASSES[c])
        return " ".join(out)

    inner = re.sub(r'class="([^"]*)"', attrs, inner)
    # the figure's <title> names the whole image: it moves to the root, beside the plate
    t = re.search(r"<title[^>]*>(.*?)</title>", inner, re.S)
    if not t:
        sys.exit("svgs.py: the agency figure has no <title>")
    inner = inner[:t.start()] + inner[t.end():]
    if re.search(r"<script|<style|var\(|url\(|href=", inner):
        sys.exit("svgs.py: the agency figure still holds a script, style, variable, url or link")
    # the article draws it on its paper plate: the same plate, the figure as is inside
    return plate(w + 16, h + 16, f'<g transform="translate(8 8)">{inner}</g>',
                 "The agent agency inside a human organisation", t.group(1).strip())


SHARED = 'stroke="#5b6a80" stroke-opacity=".5"'  # used by both sides: the plate's paper, a slate hairline


def box(x, y, w, h, name, sub, agent=False, tint=False, shared=False):
    fill = f'fill="{ACCENT}" fill-opacity=".1"' if tint else 'fill="#14294d" fill-opacity=".045"'
    stroke = f'stroke="{ACCENT if agent else RULE}"'
    if shared:
        fill, stroke = f'fill="{PAPER}"', SHARED
    cx = x + w / 2
    return (
        f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" {fill} {stroke} stroke-width="1.2"/>'
        f'<text x="{cx}" y="{y + h / 2 - 3}" font-size="13.5" font-weight="700" fill="{INK}" text-anchor="middle">{name}</text>'
        f'<text x="{cx}" y="{y + h / 2 + 13}" font-size="11.5" fill="{INK_SOFT}" text-anchor="middle">{sub}</text>'
    )


def arrow(x1, y1, x2, y2, agent=False, dash=False):
    c = ACCENT if agent else INK_FAINT
    d = ' stroke-dasharray="5 4"' if dash else ""
    m = "a" if agent else "h"
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="1.4"{d} marker-end="url(#{m})"/>'


def text(x, y, s, size=12, color=INK_SOFT, weight=None, anchor=None):
    wgt = f' font-weight="{weight}"' if weight else ""
    anc = f' text-anchor="{anchor}"' if anchor else ""
    return f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}"{wgt}{anc}>{s}</text>'


def architecture():
    defs = (
        "<defs>"
        f'<marker id="h" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
        f'<path d="M0 0 L10 5 L0 10 z" fill="{INK_FAINT}"/></marker>'
        f'<marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
        f'<path d="M0 0 L10 5 L0 10 z" fill="{ACCENT}"/></marker>'
        "</defs>"
    )
    b = [
        defs,
        text(16, 30, "How it works: the compose services, one database, one launcher on the host", 14, INK, 700),
        text(16, 48, "the operator's browser and the agents' MCP calls reach the same data", 12),
        box(24, 66, 260, 50, "browser (SPA)", "the operator"),
        box(430, 66, 266, 50, "Claude Code sessions (tmux)", "the agents", agent=True),
        arrow(160, 116, 160, 198), text(169, 152, "session cookie", 11.5),
        arrow(593, 116, 593, 198, agent=True), text(584, 152, "bearer MCP_TOKEN", 11.5, ACCENT, anchor="end"),
        f'<rect x="12" y="166" width="692" height="196" rx="8" fill="#5b6a80" fill-opacity=".1" stroke="#5b6a80" '
        'stroke-opacity=".26" stroke-width="1.2" stroke-dasharray="5 4"/>',
        text(26, 187, "docker compose", 12.5, INK, 700),
        box(24, 198, 154, 56, "web", "JSON API + SPA shell"),
        box(188, 198, 154, 56, "scanner", "git log · status · upstream"),
        box(352, 198, 154, 56, "github", "network · feed · PRs"),
        box(516, 198, 176, 56, "mcp", "MCP server, local only", agent=True),
        box(24, 266, 318, 56, "notifier", "types comments + answers into a session · watchdog", agent=True),
        box(352, 266, 340, 56, "database", "data/busyyaks.sqlite3 · or PostgreSQL", shared=True),
        text(26, 344, "every service reads and writes the one database; web, mcp and notifier also call the launcher",
             11.5),
        arrow(511, 362, 511, 404, agent=True), text(500, 388, "unix socket data/run/launcher.sock", 11.5, ACCENT,
                                                    anchor="end"),
        box(352, 404, 340, 56, "bin/launcher (host, systemd --user)", "starts tmux sessions · captures dialogs · clones",
            agent=True, tint=True),
        f'<path d="M692 432 H710 V91 H700" fill="none" stroke="{ACCENT}" stroke-width="1.4" stroke-dasharray="5 4" '
        'marker-end="url(#a)"/>',
        f'<rect x="24" y="418" width="14" height="12" rx="2" fill="#14294d" fill-opacity=".045" stroke="{RULE}" '
        'stroke-width="1.2"/>',
        text(44, 428, "operator side", 12, INK),
        f'<rect x="150" y="418" width="14" height="12" rx="2" fill="#14294d" fill-opacity=".045" stroke="{ACCENT}" '
        'stroke-width="1.2"/>',
        text(170, 428, "agent side", 12, INK),
        f'<rect x="260" y="418" width="14" height="12" rx="2" fill="{PAPER}" {SHARED} stroke-width="1.2"/>',
        text(280, 428, "both", 12, INK),
    ]
    return plate(720, 478, "".join(b), "How busyyaks works",
                 "How busyyaks works: the browser reaches the web container with a session cookie and the Claude Code "
                 "sessions reach the mcp container with a bearer token; web, scanner, github, mcp and notifier run in "
                 "docker compose over one database; a unix socket connects them to bin/launcher on the host, which "
                 "starts the tmux sessions and captures their dialogs.")


# a layout's board: "skip" = how many columns from the left are off the plate (the cards' loop still walks them),
# "slots" = how many still cards a column shows under the moving row
# the README hero (card #773): the board as busyyaks draws it, animated — a row of live sessions and three cards moving
# To do → In progress → Human Check → Merged, each with its agent's face (the kanban module's AgentFace: two eyes on a
# disc in its agent type's colour, the mood in the eyes alone). Colours from the skins (skins/aurora/skin.yml +
# skins/{dark,light}.yml vivid tokens, config/kanban.example.yml face types), a Light + Dark pair swapped by the README's
# <picture>. The motion is CSS keyframes inside the file, which a browser runs in an <img> (GitHub strips CSS from the
# README itself, not from an image); prefers-reduced-motion holds it on a still frame: one card each in In progress,
# Human Check (asking) and Merged.
HERO_SKINS = {
    "dark": {
        "bg0": "#070b18", "bg1": "#101a2e", "col": "#16223a", "card": "#17213a", "line": "#2c3d60",
        "edge": "#5a4fcf", "ink": "#e8f1ff", "dim": "#b8c7e6", "accent": "#3ddbb0", "working": "#8b7cff",
        "red": "#ff453a", "red_ink": "#ffffff", "pill": "#232b5e", "pill_ink": "#a9bbff", "eye": "#16181d",
        "faces": {"lead": "#5b9bff", "worker": "#f5d33f", "team": "#30d158", "reviewer": "#ff375f", "qa": "#40c8e0"},
        "bars": ("#5b9bff", "#ff8a3d", "#ffd60a", "#bf5af2", "#30d158"),
    },
    "light": {
        "bg0": "#f4f7fc", "bg1": "#e8eef8", "col": "#ffffff", "card": "#ffffff", "line": "#c9d4e6",
        "edge": "#a99ff0", "ink": "#0d1628", "dim": "#3a4a66", "accent": "#127a61", "working": "#5b4bd6",
        "red": "#d93a30", "red_ink": "#ffffff", "pill": "#e7e9ff", "pill_ink": "#3a47c9", "eye": "#16181d",
        "faces": {"lead": "#2f6fdb", "worker": "#b99609", "team": "#34c759", "reviewer": "#ff2d55", "qa": "#30b0c7"},
        "bars": ("#2f6fdb", "#e89a10", "#ffcc00", "#9440c4", "#34c759"),
    },
}
HERO_COLUMNS = ("To do", "In progress", "Human Check", "Merged")
HERO_CARDS = (  # lane, title, the agent type its face wears, its eyes, the label bars, the loop's offset in seconds
    (0, "Scrollbars", "worker", "round", (0, 1), 0),
    (1, "Agent models", "team", "capsule", (2,), -4),
    (2, "Release 0.4.0", "lead", "round", (3, 4), -8),
)
HERO_STILL = (  # the cards that stay put, below the moving row: column, slot, title, type, eyes, bars, pill, mood
    (0, 1, "Deploy guide", None, None, (1,), 0, None),
    (0, 2, "Chart colours", None, None, (3, 2), 0, None),
    (1, 1, "Flaky CLI test", "worker", "capsule", (4,), 1, "ponder"),
    (2, 1, "Engine re-pin", "team", "round", (0,), 2, "blocked"),
    (3, 1, "Card shots", "worker", "round", (2, 1), 3, "merged"),
    (3, 2, "Skins API", "lead", "capsule", (0,), 3, "merged"),
)
HERO_SESSIONS = (  # the live sessions row: name, agent type, eyes, mood (the app's words)
    ("teamlead", "lead", "round", "thinking"),
    ("worker_2", "worker", "capsule", "writing"),
    ("worker_3", "worker", "round", "tool"),
    ("qa", "qa", "capsule", "subagents"),
)
# the pill a card wears in each column (what the board shows on it): its words, its colours (palette keys)
HERO_PILLS = (("queued", "line", "dim"), ("writing", "pill", "pill_ink"), ("needs you", "red", "red_ink"),
              ("merged ✓", "accent", "bg0"))
HERO_LOOP = 12  # seconds a card takes from To do to Merged
HERO_LAYOUTS = {
    "wide": {
        "size": (960, 380),
        "text": ((40, 92, 14, 600, "eyebrow"), (40, 138, 38, 800, "head1"), (40, 182, 38, 800, "head2"),
                 (40, 216, 14, 400, "sub1"), (40, 236, 14, 400, "sub2")),
        "chips": {"x": 40, "y": 262, "w": 170, "h": 30, "gap": 6, "per_row": 2, "font": 11.5},
        "board": {"x": 412, "y": 36, "col": 128, "pitch": 135, "h": 320, "head": 13, "card": (116, 80),
                  "lane": 92, "title": 12, "pill": 10, "face": 22, "skip": 0, "slots": 2},
        "glows": ((160, 40, 320, 160), (820, 380, 340, 170)),
    },
    "phone": {
        "size": (600, 650),
        "text": ((28, 48, 17, 600, "eyebrow"), (28, 94, 42, 800, "head1"), (28, 140, 42, 800, "head2"),
                 (28, 176, 19, 400, "sub1"), (28, 201, 19, 400, "sub2")),
        "chips": {"x": 28, "y": 222, "w": 266, "h": 38, "gap": 8, "per_row": 2, "font": 16},
        # three columns, type ~1.6x: GitHub shows this plate in a ~358 px column (scale 0.6); To do is off the board's
        # left edge, a card slides in from it
        "board": {"x": 20, "y": 320, "col": 180, "pitch": 190, "h": 312, "head": 18, "card": (168, 112),
                  "lane": 124, "title": 19, "pill": 16, "face": 34, "skip": 1, "slots": 1},
        "glows": ((100, 20, 260, 140), (520, 640, 280, 150)),
    },
}
HERO_WORDS = {
    "eyebrow": "YOUR OWN AGENT AGENCY",
    "head1": "Merge hundreds",
    "head2": "of PRs a day.",
    "sub1": "A team-lead agent per project, a worker per card,",
    "sub2": "and every PR waits for your approval.",
}
MONO = "ui-monospace, SFMono-Regular, Menlo, monospace"
# where a face looks while in each mood (the module's poses, in the face's 64 units) and the motion around it
HERO_MOOD_LOOK = {"thinking": "ponder", "writing": "read", "tool": "scan", "subagents": "watch", "working": "glance"}


def hero_face(cx, cy, size, eyes, color, c, look, extra=""):
    """An agent's face (the module's AgentFace, 64 units): a disc, two eyes that blink and look, and the closed-eyes
    arcs (shown by a card's timeline once merged)."""
    k = size / 64

    def eye(x):
        if eyes == "capsule":
            return f'<rect class="eye" x="{x - 4.5}" y="22" width="9" height="20" rx="4.5" fill="{c["eye"]}"/>'
        return f'<circle class="eye" cx="{x}" cy="32" r="6.5" fill="{c["eye"]}"/>'

    return (
        f'<g transform="translate({cx - size / 2:g} {cy - size / 2:g}) scale({k:g})"><g class="hop"{extra}>'
        f'<circle cx="32" cy="32" r="32" fill="{color}"/>'
        f'<g class="open"{extra}><g class="wide"{extra}><g class="{look}">{eye(22)}{eye(42)}</g></g></g>'
        f'<path class="shut"{extra} d="M15 33 Q22 39 29 33 M35 33 Q42 39 49 33" fill="none" stroke="{c["eye"]}" '
        'stroke-width="4" stroke-linecap="round"/>'
        f'<circle class="ask"{extra} cx="55" cy="9" r="10" fill="{c["red"]}" stroke="{c["card"]}" stroke-width="4"/>'
        "</g></g>"
    )


def hero_pill(i, ch, b, c, attrs):
    words, bg, ink = HERO_PILLS[i]
    k = b["title"] / 12
    w, h = len(words) * b["pill"] * 0.55 + 12 * k, b["pill"] + 8 * k
    return (
        f'<g{attrs}><rect x="{10 * k:g}" y="{ch - h - 9 * k:g}" width="{w:g}" height="{h:g}" rx="{h / 2:g}" '
        f'fill="{c[bg]}"/><text x="{16 * k:g}" y="{ch - 9 * k - h / 2 + b["pill"] * 0.36:g}" font-size="{b["pill"]}" '
        f'font-weight="600" fill="{c[ink]}">{words}</text></g>'
    )


def hero_labels(bars, b, c):
    k = b["title"] / 12
    return "".join(
        f'<rect x="{(10 + i * 26) * k:g}" y="{10 * k:g}" width="{22 * k:g}" height="{5 * k:g}" rx="{2.5 * k:g}" '
        f'fill="{c["bars"][bar]}"/>'
        for i, bar in enumerate(bars)
    )


def hero_title(title, b, c):
    k = b["title"] / 12
    return (f'<text x="{10 * k:g}" y="{20 * k + b["title"] * 1.1:g}" font-size="{b["title"]}" font-weight="600" '
            f'fill="{c["ink"]}">{title}</text>')


def hero_card(lane, title, agent_type, eyes, bars, delay, c, b):
    cw, ch = b["card"]
    k = b["title"] / 12
    x = b["x"] - b["skip"] * b["pitch"] + (b["col"] - cw) / 2  # in To do's column, on the plate or off it
    y = b["y"] + b["head"] * 3.4  # one row: a third of the loop apart, two never share a column
    a = f'style="animation-delay:{delay}s"'
    face = hero_face(cw - 8 * k - b["face"] / 2, ch - 9 * k - b["face"] / 2, b["face"], eyes, c["faces"][agent_type],
                     c, "glance", f" {a}")
    pills = "".join(hero_pill(i, ch, b, c, f' class="p{i}" {a}') for i in range(len(HERO_PILLS)))
    return (
        f'<g class="card c{lane}" {a}><g transform="translate({x:g} {y:g})">'
        f'<rect class="edge" {a} width="{cw}" height="{ch}" rx="{12 * k:g}" fill="{c["card"]}" stroke="{c["edge"]}" '
        'stroke-width="1.5"/>'
        f"{hero_labels(bars, b, c)}{hero_title(title, b, c)}{pills}{face}</g></g>"
    )


def hero_still_card(col, slot, title, agent_type, eyes, bars, pill, mood, c, b):
    if col < b["skip"] or slot > b["slots"]:
        return ""
    cw, ch = b["card"]
    k = b["title"] / 12
    x = b["x"] + (col - b["skip"]) * b["pitch"] + (b["col"] - cw) / 2
    y = b["y"] + b["head"] * 3.4 + slot * b["lane"]
    edge = {2: c["red"], 3: c["accent"]}.get(pill, c["line"])
    face = ""
    if agent_type:
        look = {"ponder": "ponder", "blocked": "glance", "merged": "glance"}[mood]
        face = hero_face(cw - 8 * k - b["face"] / 2, ch - 9 * k - b["face"] / 2, b["face"], eyes,
                         c["faces"][agent_type], c, look, f' data-mood="{mood}"')
    return (
        f'<g class="still" transform="translate({x:g} {y:g})"><rect width="{cw}" height="{ch}" rx="{12 * k:g}" '
        f'fill="{c["card"]}" fill-opacity=".8" stroke="{edge}" stroke-opacity=".8" stroke-width="1.2"/>'
        f"{hero_labels(bars, b, c)}{hero_title(title, b, c)}{hero_pill(pill, ch, b, c, '')}{face}</g>"
    )


def hero_chips(c, ch):
    out = []
    for i, (name, agent_type, eyes, mood) in enumerate(HERO_SESSIONS):
        x = ch["x"] + (i % ch["per_row"]) * (ch["w"] + ch["gap"])
        y = ch["y"] + (i // ch["per_row"]) * (ch["h"] + ch["gap"])
        f, h = ch["font"], ch["h"]
        face = h - 10
        name_x = 5 + face + 8
        mood_x = name_x + len(name) * f * 0.62 + 10
        out.append(
            f'<g transform="translate({x} {y})"><rect width="{ch["w"]}" height="{h}" rx="{h / 2:g}" fill="{c["col"]}" '
            f'fill-opacity=".7" stroke="{c["line"]}"/>'
            f'{hero_face(5 + face / 2, h / 2, face, eyes, c["faces"][agent_type], c, HERO_MOOD_LOOK[mood])}'
            f'<text x="{name_x:g}" y="{h / 2 + f * 0.36:g}" font-size="{f}" font-family="{MONO}" '
            f'fill="{c["ink"]}">{name}</text>'
            f'<circle cx="{mood_x:g}" cy="{h / 2:g}" r="{f * 0.25:g}" fill="{c["pill_ink"]}"/>'
            f'<text x="{mood_x + f * 0.6:g}" y="{h / 2 + f * 0.36:g}" font-size="{f}" font-family="{MONO}" '
            f'fill="{c["pill_ink"]}">{mood}</text></g>'
        )
    return "".join(out)


def hero_style(c, pitch):
    x1, x2, x3 = pitch, pitch * 2, pitch * 3
    loop = f"{HERO_LOOP}s"
    # the card's four phases on its timeline: To do < 19 % ≤ In progress < 43 % ≤ Human Check < 67 % ≤ Merged; a pill
    # is on in its phase only, switched (two keyframes at each edge: no fade)
    edges = (0, 19, 43, 67, 100)
    pills = "".join(
        f".card .p{i}{{animation:p{i} {loop} linear infinite}}@keyframes p{i}{{"
        + "".join(
            f"{lo}%,{hi - 0.1 if hi < 100 else 100:g}%{{opacity:{1 if j == i else 0}}}"
            for j, (lo, hi) in enumerate(zip(edges, edges[1:]))
        )
        + "}"
        for i in range(4)
    )
    return (
        "<style>"
        f".card{{animation:move {loop} cubic-bezier(.6,0,.2,1) infinite}}"
        f".edge{{animation:edge {loop} linear infinite}}"
        f"{pills}"
        f".card .hop{{animation:hop {loop} linear infinite}}"
        ".open .wide,.eye{transform-box:fill-box;transform-origin:center}"
        f".card .wide{{animation:wide {loop} ease-in-out infinite}}"
        f".card .open{{animation:open {loop} linear infinite}}.shut{{opacity:0}}.card .p1,.card .p2,.card .p3{{opacity:0}}"
        f".card .shut{{animation:shut {loop} linear infinite}}.ask{{opacity:0}}"
        f".card .ask{{animation:ask {loop} linear infinite}}"
        "@keyframes ask{0%,42.9%,67%,100%{opacity:0}43%,66.9%{opacity:1}}"
        ".eye{animation:blink 4.6s infinite}"
        ".glance{animation:glance 5.2s infinite}.ponder{animation:ponder 5.6s ease-in-out infinite}"
        ".read{animation:read 2.6s infinite}.scan{animation:scan 2.2s infinite}.watch{animation:watch 3.6s infinite}"
        '[data-mood="blocked"] .wide{transform:scale(1.3)}[data-mood="blocked"].hop{animation:bounce 2.4s infinite}'
        '[data-mood="merged"] .open{opacity:0}[data-mood="merged"].shut{opacity:1}[data-mood="blocked"].ask{opacity:1}'
        "@keyframes bounce{0%,40%,100%{transform:translateY(0)}10%{transform:translateY(-5px)}20%{transform:"
        "translateY(0)}28%{transform:translateY(-2px)}}"
        ".glow{animation:drift 18s ease-in-out infinite alternate}"
        ".glow2{animation:drift 22s ease-in-out infinite alternate-reverse}"
        "@keyframes move{0%{transform:translateX(0);opacity:0}4%,16%{transform:translateX(0);opacity:1}"
        f"22%,40%{{transform:translateX({x1}px)}}46%,64%{{transform:translateX({x2}px)}}"
        f"70%,92%{{transform:translateX({x3}px);opacity:1}}97%,100%{{transform:translateX({x3}px);opacity:0}}}}"
        f"@keyframes edge{{0%,42.9%{{stroke:{c['edge']}}}43%,66.9%{{stroke:{c['red']}}}67%,100%{{stroke:{c['accent']}}}}}"
        # waiting for you: wide eyes and a small double hop now and then (the module's m-blocked)
        "@keyframes wide{0%,42.9%,67%,100%{transform:scale(1)}44%,66%{transform:scale(1.3)}}"
        "@keyframes hop{0%,46%,49%,52%,55%,58%,61%,64%,100%{transform:translateY(0)}47.5%,56.5%{transform:"
        "translateY(-5px)}50.5%,59.5%{transform:translateY(-2px)}}"
        # merged: the eyes close, content
        "@keyframes open{0%,68.9%{opacity:1}69%,100%{opacity:0}}"
        "@keyframes shut{0%,68.9%{opacity:0}69%,100%{opacity:1}}"
        "@keyframes blink{0%,22%,27%,64%,68%,72%,100%{transform:scaleY(1)}24%,66%,70%{transform:scaleY(.08)}}"
        "@keyframes glance{0%,28%,84%,100%{transform:translate(0,0)}32%,50%{transform:translate(-5px,0)}"
        "55%,78%{transform:translate(5px,-1px)}}"
        "@keyframes ponder{0%,100%{transform:translate(-4px,-9px)}50%,62%{transform:translate(5px,-9px)}}"
        "@keyframes read{0%{transform:translate(-6px,8px)}80%{transform:translate(6px,8px)}"
        "90%,100%{transform:translate(-6px,8px)}}"
        "@keyframes scan{0%,22%,100%{transform:translate(-5px,0)}33%,55%{transform:translate(0,0)}"
        "66%,88%{transform:translate(5px,0)}}"
        "@keyframes watch{0%,40%,100%{transform:translate(-10px,0)}50%,90%{transform:translate(10px,0)}}"
        "@keyframes drift{0%{transform:translate(0,0)}100%{transform:translate(60px,-24px)}}"
        "@media (prefers-reduced-motion:reduce){*{animation:none!important}.card{opacity:1}"
        f".c0{{transform:translateX({x2}px)}}.c0 .p0{{opacity:0}}.c0 .p2{{opacity:1}}.c0 .edge{{stroke:{c['red']}}}"
        ".c0 .wide{transform:scale(1.3)}.c0 .ask{opacity:1}"
        f".c1{{transform:translateX({x3}px)}}.c1 .p0{{opacity:0}}.c1 .p3{{opacity:1}}.c1 .edge{{stroke:{c['accent']}}}"
        ".c1 .open{opacity:0}.c1 .shut{opacity:1}"
        f".c2{{transform:translateX({x1}px)}}.c2 .p0{{opacity:0}}.c2 .p1{{opacity:1}}}}"
        "</style>"
    )


def hero_defs(c, w, h, b):
    board_w = b["pitch"] * (len(HERO_COLUMNS) - b["skip"] - 1) + b["col"]
    return (
        f'<defs><linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{c["bg0"]}"/>'
        f'<stop offset="1" stop-color="{c["bg1"]}"/></linearGradient>'
        f'<radialGradient id="g1"><stop offset="0" stop-color="{c["accent"]}" stop-opacity=".35"/>'
        f'<stop offset="1" stop-color="{c["accent"]}" stop-opacity="0"/></radialGradient>'
        f'<radialGradient id="g2"><stop offset="0" stop-color="{c["working"]}" stop-opacity=".35"/>'
        f'<stop offset="1" stop-color="{c["working"]}" stop-opacity="0"/></radialGradient>'
        f'<clipPath id="plate"><rect width="{w}" height="{h}" rx="16"/></clipPath>'
        f'<clipPath id="board"><rect x="{b["x"]}" y="{b["y"]}" width="{board_w}" height="{b["h"]}"/></clipPath></defs>'
    )


def hero_text(c, lines):
    out = []
    for x, y, size, weight, role in lines:
        fill = {"eyebrow": c["accent"], "head1": c["ink"], "head2": c["ink"]}.get(role, c["dim"])
        spacing = ' letter-spacing=".06em"' if role == "eyebrow" else ""
        out.append(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}"{spacing}>'
                   f"{HERO_WORDS[role]}</text>")
    return "".join(out)


def hero_board(c, b):
    shown = list(enumerate(HERO_COLUMNS))[b["skip"]:]
    k = b["head"] / 13
    cols = "".join(
        f'<rect x="{b["x"] + n * b["pitch"]}" y="{b["y"]}" width="{b["col"]}" height="{b["h"]}" rx="14" '
        f'fill="{c["col"]}" fill-opacity=".5" stroke="{c["line"]}" stroke-opacity=".7"/>'
        f'<circle cx="{b["x"] + 14 * k + n * b["pitch"]:g}" cy="{b["y"] + b["head"] * 1.75:g}" r="{3.5 * k:g}" '
        f'fill="{(c["dim"], c["pill_ink"], c["red"], c["accent"])[i]}"/>'
        f'<text x="{b["x"] + 23 * k + n * b["pitch"]:g}" y="{b["y"] + b["head"] * 2.1:g}" font-size="{b["head"]}" '
        f'font-weight="700" fill="{c["ink"]}">{name}</text>'
        for n, (i, name) in enumerate(shown)
    )
    still = "".join(hero_still_card(*card, c, b) for card in HERO_STILL)
    moving = "".join(hero_card(*card, c, b) for card in HERO_CARDS)
    return f'{cols}{still}<g clip-path="url(#board)">{moving}</g>'


def hero(skin, layout):
    c = HERO_SKINS[skin]
    spec = HERO_LAYOUTS[layout]
    w, h = spec["size"]
    (gx1, gy1, rx1, ry1), (gx2, gy2, rx2, ry2) = spec["glows"]
    body = (
        f'<g clip-path="url(#plate)"><rect width="{w}" height="{h}" fill="url(#bg)"/>'
        f'<ellipse class="glow" cx="{gx1}" cy="{gy1}" rx="{rx1}" ry="{ry1}" fill="url(#g1)"/>'
        f'<ellipse class="glow2" cx="{gx2}" cy="{gy2}" rx="{rx2}" ry="{ry2}" fill="url(#g2)"/></g>'
        f'<rect x=".5" y=".5" width="{w - 1}" height="{h - 1}" rx="16" fill="none" stroke="{c["line"]}"/>'
        f"{hero_text(c, spec['text'])}{hero_chips(c, spec['chips'])}{hero_board(c, spec['board'])}"
    )
    label = ("busyyaks: merge hundreds of PRs a day. Agent sessions at work, each with its face, and a small kanban "
             "board where their cards move from To do through In progress and Human Check, where they wait for the "
             "operator, to Merged.")
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" '
        f'aria-label="{label}" font-family="{LOGO_FONT}"><title>{label}</title>'
        f"{hero_style(c, spec['board']['pitch'])}{hero_defs(c, w, h, spec['board'])}{body}</svg>\n"
    )


def write(path, svg):
    with open(path, "w") as f:
        f.write(svg)
    print(f"{path} {len(svg)} bytes")


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit("usage: svgs.py <module checkout> [<article page.html>]")
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.dirname(os.path.dirname(here))
    module = sys.argv[1]
    write(os.path.join(repo, "docs/images/architecture.svg"), architecture())
    for skin in HERO_SKINS:
        write(os.path.join(repo, f"docs/images/hero-{skin}.svg"), hero(skin, "wide"))
        write(os.path.join(repo, f"docs/images/hero-phone-{skin}.svg"), hero(skin, "phone"))
    for skin in SKINS:
        write(os.path.join(module, f"docs/images/logo-{skin}.svg"), module_logo(repo, skin))
    if len(sys.argv) == 3:
        write(os.path.join(repo, "docs/images/agency.svg"), agency(sys.argv[2]))


if __name__ == "__main__":
    main()
