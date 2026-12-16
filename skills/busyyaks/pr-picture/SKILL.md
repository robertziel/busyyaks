---
name: pr-picture
description: How each picture of a PR description is made from the change's actual case — the form picked from its shape, the swap test, the SVG look, GIFs and stills, where they are stored.
dispatch: the worker, when a PR description's Visual needs a picture, before drawing it; the reviewer, on every picture it reviews
---
# PR picture standard

A picture shows THIS change's real problem, drawn anew each time. A relabelled template, a
fixed set of panels or boxes that could describe any change is a defect. Which picture a change needs at all is decided
by the Visual table of the `pr-description` skill; this skill is how to make it. The SVG's look (size, type, colours,
arrows, accessibility) and its parts sheet are in `svg-style.md` beside this file.

## The shape comes from the change

The content and the layout are designed fresh for each change. Steps:

1. **The actual case.** The picture shows this change's real problem concretely: the real parts by the names a reader
   knows ("the board", "the launcher", "a card's gate"), the real input or event that went wrong, what the user
   actually saw (the message, the wrong value, the measured number), and what happens now with the same input. A box
   whose words could describe any change ("the problem", "the new path", "a step", "Outside input", "The reader",
   "First benefit") is refused. Generic placeholders are refused.
2. **Question.** Write the one question the picture answers.
3. **Form.** Pick it from the table (combine where the change needs it):

   | The change is about | Form |
   |---|---|
   | the order of events between actors | lanes, one per actor, time downward |
   | a path something takes | a flow, left to right |
   | the states a thing goes through | a state diagram with labelled transitions |
   | a choice | a decision tree |
   | one part changed in a larger system | a map of the system with that part highlighted |
   | numbers that moved | bars, before and after, with the measured values |
   | which cases a rule covers | a grid of cases by outcomes |
   | the structure itself differs | before and after side by side, each side drawing ITS OWN structure, not the same boxes recoloured |

4. **Sketch** the positions on paper or in text, then write the SVG from scratch, never from an earlier PR's picture
   or from the parts sheet.
5. **Render and look** (below).
6. **Swap test.** If this picture, with only its words changed, would fit another PR, it is a template: redraw it.

## Making the pictures

- **SVG**: a file in the look of `svg-style.md`; self-contained (no script, no external font or image), its own
  background so it reads on light and dark pages, text a non-technical reader follows. Render it once with headless
  Chrome (`google-chrome --headless --screenshot=out.png --window-size=<width>,<height + 150> file:///<dir>/x.svg`: a
  window of the picture's own height cuts its bottom off) and look at it:
  - no text runs outside its box or panel;
  - no arrow goes through text;
  - the bottom is not cut off (the last panel's border is whole);
  - the colours mean what the look says, and the drawing answers the question of step 2.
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
that is someone else's: the branch goes on the fork. On a public repo the picture is drawn from the generic parts of
the change, never a live deployment; other pictures only from a demo or test stack. No GIF or video there.
