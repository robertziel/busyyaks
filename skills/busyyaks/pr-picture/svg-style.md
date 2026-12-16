# SVG picture style

The architecture picture of a PR description has one LOOK, on private and public PRs alike, and a LAYOUT drawn anew
for every change (the `pr-picture` skill: the actual case, the form, the swap test). A mermaid or text diagram does
not replace it. Never start from an earlier PR's picture or from the parts sheet below: they show the look, not a
layout.

## The look

Shared by every picture.

| Part | Rule |
|---|---|
| Size | 1200 wide (`viewBox` and `width`), height as the drawing needs: `viewBox`, `height` and the background `<rect>` always change together; white background (`#fff`), so it reads on light and dark pages |
| Font | `Inter,Segoe UI,Helvetica,Arial,sans-serif` on the root; no external font |
| Title | at (40, 52), 28, bold, ink `#1b2230`; it names the picture's topic, never a slogan; the `<title>` says the same |
| Subtitle | at (40, 82), 17, grey `#5a6478`: one sentence, who does what and who reads the result |
| Boxes | rounded (radius 10), stroke 1.8, a bold 16 name and a 14 detail line; any width or height the content needs; a group may sit in a panel (fill `#fafbfd`, border `#cfd5e0`, radius 14) |
| Colours | red `#b42318` on `#fdecea` = the problem; green `#12703a` on `#e6f5ec` = the new or good path; blue `#2456b8` on `#e9f0fd` = the reader or the starting point; amber `#c98a12` on `#fff5e0` = outside input; white with a `#cfd5e0` stroke = neutral; white with a red stroke = who meets the problem |
| Arrows | line 2.5 with a head, in the colour of what they carry: red problem, green new path, grey `#5a6478` neutral; one `<marker>` per colour; never through a box or a text |
| Text | smallest text anywhere is 14; what a reader who is not technical follows: no file names, commands or code words |
| Accessibility | `role="img"`, an `aria-label` that says in one or two sentences what the picture shows, a filled `<title>` (the 28 px title, never a slogan) |
| Self-contained | no script, no external href or image, no `<foreignObject>` |

## Parts

These are parts, not a layout: never copy this sheet's arrangement.

```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 520" width="1200" height="520" role="img" aria-label="A legend of the parts of the PR picture style: six box colours with their meaning and three arrow colours. It is a parts sheet, not a layout." font-family="Inter,Segoe UI,Helvetica,Arial,sans-serif">
  <title>Parts of the PR picture style</title>
  <defs>
    <marker id="k" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">
      <path d="M0 0L10 5L0 10z" fill="#5a6478"/>
    </marker>
    <marker id="r" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">
      <path d="M0 0L10 5L0 10z" fill="#b42318"/>
    </marker>
    <marker id="g" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">
      <path d="M0 0L10 5L0 10z" fill="#12703a"/>
    </marker>
  </defs>
  <rect width="1200" height="520" fill="#fff"/>
  <text x="40" y="52" font-size="28" fill="#1b2230" text-anchor="start" font-weight="700">Parts of the PR picture style</text>
  <text x="40" y="82" font-size="17" fill="#5a6478" text-anchor="start" font-weight="400">Boxes and arrows, each with its meaning; the arrangement is yours to draw.</text>
  <rect x="40" y="120" width="340" height="64" rx="10" fill="#fdecea" stroke="#b42318" stroke-width="1.8"/>
  <text x="210" y="148" font-size="16" fill="#b42318" text-anchor="middle" font-weight="700">Red = trouble</text>
  <text x="210" y="169" font-size="14" fill="#b42318" text-anchor="middle" font-weight="400">red on pale red</text>
  <rect x="430" y="120" width="340" height="64" rx="10" fill="#e6f5ec" stroke="#12703a" stroke-width="1.8"/>
  <text x="600" y="148" font-size="16" fill="#12703a" text-anchor="middle" font-weight="700">Green = fixed</text>
  <text x="600" y="169" font-size="14" fill="#12703a" text-anchor="middle" font-weight="400">green on pale green</text>
  <rect x="820" y="120" width="340" height="64" rx="10" fill="#e9f0fd" stroke="#2456b8" stroke-width="1.8"/>
  <text x="990" y="148" font-size="16" fill="#2456b8" text-anchor="middle" font-weight="700">Blue = who starts</text>
  <text x="990" y="169" font-size="14" fill="#2456b8" text-anchor="middle" font-weight="400">blue on pale blue</text>
  <rect x="40" y="220" width="340" height="64" rx="10" fill="#fff5e0" stroke="#c98a12" stroke-width="1.8"/>
  <text x="210" y="248" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">Amber = from outside</text>
  <text x="210" y="269" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">amber on pale amber</text>
  <rect x="430" y="220" width="340" height="64" rx="10" fill="#fff" stroke="#cfd5e0" stroke-width="1.8"/>
  <text x="600" y="248" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">Grey stroke = plain</text>
  <text x="600" y="269" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">white with a grey stroke</text>
  <rect x="820" y="220" width="340" height="64" rx="10" fill="#fff" stroke="#b42318" stroke-width="1.8"/>
  <text x="990" y="248" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">Red stroke = hit by it</text>
  <text x="990" y="269" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">white with a red stroke</text>
  <line x1="40" y1="340" x2="200" y2="340" stroke="#b42318" stroke-width="2.5" marker-end="url(#r)"/>
  <text x="220" y="345" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">Red arrow: carries the trouble</text>
  <line x1="40" y1="390" x2="200" y2="390" stroke="#12703a" stroke-width="2.5" marker-end="url(#g)"/>
  <text x="220" y="395" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">Green arrow: carries the fix</text>
  <line x1="40" y1="440" x2="200" y2="440" stroke="#5a6478" stroke-width="2.5" marker-end="url(#k)"/>
  <text x="220" y="445" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">Grey arrow: plain</text>
  <text x="40" y="496" font-size="14" fill="#5a6478" text-anchor="start" font-weight="400">Smallest text is 14; names 16 bold; this sheet is parts only.</text>
</svg>
```

## Looking at the render

Render it once (`google-chrome --headless --screenshot=out.png --window-size=1200,<picture height + 150>
file:///<dir>/x.svg`) and look at the PNG. Check:

- no text runs outside its box or panel;
- no arrow goes through text;
- the bottom is not cut off (the last panel's border is whole);
- the colours mean what the table says, and the drawing answers the question of step 2.
