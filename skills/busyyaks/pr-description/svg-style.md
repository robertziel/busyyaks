# SVG picture style

The architecture picture of a PR description has one look, on private and public PRs alike. A mermaid or text diagram
does not replace it. Copy the example below, change the texts, the number of boxes and the arrows; keep the rest.

## The style

| Part | Rule |
|---|---|
| Size | 1200 wide (`viewBox` and `width`), height as needed: `viewBox`, `height` and the background `<rect>` always change together; white background (`#fff`), so it reads on light and dark pages |
| Font | `Inter,Segoe UI,Helvetica,Arial,sans-serif` on the root; no external font |
| Title | at (40, 52), 28, bold, ink `#1b2230`; it names the picture's topic, never a slogan; the `<title>` says the same |
| Subtitle | at (40, 82), 17, grey `#5a6478`: one sentence, who does what and who reads the result |
| Panels | two side by side, 546 wide, x 40 and 614, fill `#fafbfd`, border `#cfd5e0`, radius 14; left HOW IT WORKED with a red header band (`#fdecea`, text `#b42318`), right HOW IT WORKS NOW with a green band (`#e6f5ec`, text `#12703a`); header 19 bold capitals |
| Boxes | rounded (radius 10), 64 high, stroke 1.8; a bold 16 name and a 14 detail line below it; smallest text anywhere is 14 |
| More boxes | a row every 104 down (y 176, 280, 384, …); in one row two boxes 244 wide or three 158 wide, 14 apart; lines between rows may run diagonally, never through a box or a text. One more row = both panels 104 taller, and everything below them 104 lower |
| Colours | red `#b42318` on `#fdecea` = the problem; green `#12703a` on `#e6f5ec` = the new or good path; blue `#2456b8` on `#e9f0fd` = the reader or the starting point; amber `#c98a12` on `#fff5e0` = outside input; white with a `#cfd5e0` stroke = neutral; white with a red stroke = who meets the problem |
| Arrows | line 2.5 with a head, in the colour of what they carry: red problem, green new path, grey `#5a6478` neutral; one `<marker>` per colour |
| Why it matters | a white panel under the two, title 18 bold, up to three blue cards (17 bold blue head, 16 ink body); one of them says what stays the same |
| Words | what a reader who is not technical follows: no file names, commands or code words |
| Accessibility | `role="img"`, an `aria-label` that says in one or two sentences what the picture shows, a filled `<title>` |
| Self-contained | no script, no external href or image, no `<foreignObject>` |

## Example to copy

```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 736" width="1200" height="736" role="img" aria-label="Before, one step decided everything and the reader found mistakes late. Now two steps each have one job and the reader gets a checked result." font-family="Inter,Segoe UI,Helvetica,Arial,sans-serif">
  <title>How the input is checked</title>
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
  <rect width="1200" height="736" fill="#fff"/>
  <text x="40" y="52" font-size="28" fill="#1b2230" text-anchor="start" font-weight="700">How the input is checked</text>
  <text x="40" y="82" font-size="17" fill="#5a6478" text-anchor="start" font-weight="400">One sentence: who does what, and who reads the result.</text>
  <rect x="40" y="106" width="546" height="364" rx="14" fill="#fafbfd" stroke="#cfd5e0" stroke-width="1.5"/>
  <path d="M40 154V120a14 14 0 0 1 14-14h518a14 14 0 0 1 14 14v34z" fill="#fdecea"/>
  <text x="62" y="137" font-size="19" fill="#b42318" text-anchor="start" font-weight="700">HOW IT WORKED</text>
  <rect x="62" y="176" width="502" height="64" rx="10" fill="#fff5e0" stroke="#c98a12" stroke-width="1.8"/>
  <text x="313" y="204" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">Outside input</text>
  <text x="313" y="225" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">what arrives from a person or another system</text>
  <line x1="313" y1="240" x2="313" y2="277" stroke="#5a6478" stroke-width="2.5" marker-end="url(#k)"/>
  <rect x="62" y="280" width="502" height="64" rx="10" fill="#fdecea" stroke="#b42318" stroke-width="1.8"/>
  <text x="313" y="308" font-size="16" fill="#b42318" text-anchor="middle" font-weight="700">One step does everything</text>
  <text x="313" y="329" font-size="14" fill="#b42318" text-anchor="middle" font-weight="400">the problem, in everyday words</text>
  <line x1="313" y1="344" x2="313" y2="381" stroke="#b42318" stroke-width="2.5" marker-end="url(#r)"/>
  <rect x="62" y="384" width="502" height="64" rx="10" fill="#fff" stroke="#b42318" stroke-width="1.8"/>
  <text x="313" y="412" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">The reader</text>
  <text x="313" y="433" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">what they had to deal with</text>
  <rect x="614" y="106" width="546" height="364" rx="14" fill="#fafbfd" stroke="#cfd5e0" stroke-width="1.5"/>
  <path d="M614 154V120a14 14 0 0 1 14-14h518a14 14 0 0 1 14 14v34z" fill="#e6f5ec"/>
  <text x="636" y="137" font-size="19" fill="#12703a" text-anchor="start" font-weight="700">HOW IT WORKS NOW</text>
  <rect x="636" y="176" width="502" height="64" rx="10" fill="#fff5e0" stroke="#c98a12" stroke-width="1.8"/>
  <text x="887" y="204" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">Outside input</text>
  <text x="887" y="225" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">the same input as before</text>
  <line x1="887" y1="240" x2="887" y2="277" stroke="#12703a" stroke-width="2.5" marker-end="url(#g)"/>
  <rect x="636" y="280" width="502" height="64" rx="10" fill="#e6f5ec" stroke="#12703a" stroke-width="1.8"/>
  <text x="887" y="308" font-size="16" fill="#12703a" text-anchor="middle" font-weight="700">Two steps, one job each</text>
  <text x="887" y="329" font-size="14" fill="#12703a" text-anchor="middle" font-weight="400">the new path, in everyday words</text>
  <line x1="887" y1="344" x2="887" y2="381" stroke="#12703a" stroke-width="2.5" marker-end="url(#g)"/>
  <rect x="636" y="384" width="502" height="64" rx="10" fill="#e9f0fd" stroke="#2456b8" stroke-width="1.8"/>
  <text x="887" y="412" font-size="16" fill="#1b2230" text-anchor="middle" font-weight="700">The reader</text>
  <text x="887" y="433" font-size="14" fill="#1b2230" text-anchor="middle" font-weight="400">what they get now</text>
  <rect x="40" y="496" width="1120" height="216" rx="14" fill="#fff" stroke="#cfd5e0" stroke-width="1.5"/>
  <text x="62" y="530" font-size="18" fill="#1b2230" text-anchor="start" font-weight="700">WHY IT MATTERS</text>
  <rect x="62" y="550" width="352" height="140" rx="10" fill="#e9f0fd"/>
  <text x="80" y="580" font-size="17" fill="#2456b8" text-anchor="start" font-weight="700">First benefit</text>
  <text x="80" y="608" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">One short sentence on what</text>
  <text x="80" y="631" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">gets easier or safer, in words</text>
  <text x="80" y="654" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">anyone follows.</text>
  <rect x="424" y="550" width="352" height="140" rx="10" fill="#e9f0fd"/>
  <text x="442" y="580" font-size="17" fill="#2456b8" text-anchor="start" font-weight="700">Second benefit</text>
  <text x="442" y="608" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">Another sentence, about a</text>
  <text x="442" y="631" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">mistake that can no longer</text>
  <text x="442" y="654" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">go unnoticed.</text>
  <rect x="786" y="550" width="352" height="140" rx="10" fill="#e9f0fd"/>
  <text x="804" y="580" font-size="17" fill="#2456b8" text-anchor="start" font-weight="700">What stays the same</text>
  <text x="804" y="608" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">Name what does not change,</text>
  <text x="804" y="631" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">so nobody reads the picture</text>
  <text x="804" y="654" font-size="16" fill="#1b2230" text-anchor="start" font-weight="400">as a removal.</text>
</svg>
```

## Looking at the render

Render it once (`google-chrome --headless --screenshot=out.png --window-size=1200,<picture height + 150>
file:///<dir>/x.svg`) and look at the PNG. Check:

- no text runs outside its box or panel;
- no arrow goes through text;
- the bottom is not cut off (the last panel's border is whole);
- left and right panels line up, and the colours mean what the table says.
