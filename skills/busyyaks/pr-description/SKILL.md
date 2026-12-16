---
name: pr-description
description: The one standard for every pull request description on every repo — the sections in order, the Visual table (SVG infographic, GIF, still), the rules, how to make and store the pictures.
dispatch: the worker when it opens a PR and before every handoff; the reviewer, on every head it reviews
---
# PR description standard

Every PR description follows this, on every repo, with or without a template. A repo's own
template sections stay; the ones missing from it are added, in this order.

**When**: written when the PR is opened, complete before the handoff, updated with every new head (a stale number or
picture is a defect).

## Sections, in order

| # | Heading (exact) | Holds |
|---|---|---|
| 1 | first line | card, head sha, base branch + sha |
| 2 | `## Summary` | for a reader who is not technical: what went wrong; what is different now, the key change in **bold**; one everyday comparison; a table What happened / Before / After |
| 3 | `### What impact does this have on the app?` | when you notice it, when you do not, what breaks or gets less convenient |
| 4 | `## Visual` | the table below |
| 5 | `## What` | the change, short bullets |
| 6 | `## Why` | the real case; `Why not <alternative>?` when there is a real one |
| 7 | `## When it happens` | table: case / what it needs |
| 8 | `## Before / after` | the technical table |
| 9 | `## Code` | main files; table files / added / removed for production code, tests, docs |
| 10 | `## Verified` | table check / result: CI on the head, live runs, the tests that fail without the change; then Speed (or "not measured"), Remaining risk, **Not verified** |

## Visual

| Part | When | Form |
|---|---|---|
| Architecture before / after | the change alters how parts work together or who decides what | ONE SVG infographic in our style (`svg-style.md`, with an example to copy): how it worked, how it works now, why it matters, in words a non-technical reader follows. A mermaid or text diagram does not replace it, on private and public PRs alike |
| The change in action | it can be shown visibly (terminal output, a page, a flow) | a GIF of a real run, old build then new build, one per change |
| A still | visible, but nothing moves | before and after side by side, the changed area boxed (core § Proof images) |
| Nothing to show | internal change, no visible effect | one line saying so, never an invented picture |

Under the pictures: which builds were recorded, and what was added, shortened or cut.

## Rules

- A heading is exactly the one in the table, nothing added after it. No slogan in any heading or picture title: a
  picture's title names its topic, e.g. "How a project's allowed_domains is applied".
- Short, plain language; data in tables. Every number is measured, with the commit it was measured on.
- Say what stays, not only what changes (a "the wrong line is gone" picture can read as "the warning is gone").
- Answers to the operator's review questions go into the description too, not only on the card.
- A part that does not apply gets ONE line ("Speed: not measured"), never silently dropped.

## Making the pictures

- **SVG**: written as a file in the look of `svg-style.md` (read it, copy its example); self-contained (no script, no
  external font or image), its own background so it reads on light and dark pages, text a non-technical reader
  follows. Render it once with headless Chrome
  (`google-chrome --headless --screenshot=out.png --window-size=<width>,<height + 150> file:///<dir>/x.svg`: a window
  of the picture's own height cuts its bottom off) and look at it.
- **GIF of a terminal run**: record a `.cast` (asciinema; v2 JSON lines), then
  `docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/data ghcr.io/asciinema/agg run.cast run.gif`
  (`--user` keeps the output yours; checked on a tiny hand-written cast). Old build first, then the new one.
- **GIF of a web page**: frames from headless Chrome / puppeteer in Docker, joined into a GIF; same two builds.
- No secret, token, host or private path on screen.

## Where the pictures live

A `card/<id>-media` branch on the PR's PRIVATE remote: an orphan branch holding only the media, never merged; link
each picture by commit sha so a later push cannot change it. Or attachments on the PR. Never commit media into the
change's own branch.

A PUBLIC repo (the SVG; no GIF): an orphan branch `docs/<topic>-media` in that repo holding only the pictures, never
merged, no card number in its name; link each picture by commit sha
(`raw.githubusercontent.com/<owner>/<repo>/<sha>/<file>.svg`). The SVG's text is leak-checked before the push. A repo
that is someone else's: the branch goes on the fork.

## Public repos

The text is for everyone: the repo's leak rules win. No card number, private link or private host; the first line is
only head + base. An SVG architecture picture is expected where the change needs one, drawn from the generic parts,
never a live deployment; other pictures only from a demo or test stack. No GIF or video there.
