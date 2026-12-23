// The compact density's stylesheet, read as written: every rule is under :root[data-density="compact"] (so the
// comfortable density is each skin untouched), nothing is forced with !important, every colour is a skin token (so it
// holds over any skin) and nothing follows the system scheme. Its rules win over a page stylesheet's by their extra
// :root[data-density] alone, wherever it is imported. No layout engine here: the rendered check is the change's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");
const css = read("../styles/density.css").replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => read(`../../../skins/${name}.yml`);
// every style rule's selector list, media blocks opened (an @media line is not a selector)
const selectors = [...css.matchAll(/([^{}]+)\{[^{}]*\}/g)].map((m) => m[1]!.replace(/@media[^{]*\{/g, "").trim());
// the sheet cut at its top level: every @media block with its body, and the rules outside any block
function cut(sheet: string): { media: { query: string; body: string }[]; outside: string } {
  const media: { query: string; body: string }[] = [];
  let outside = "";
  for (let i = 0; i < sheet.length;) {
    const at = sheet.startsWith("@media", i) ? /^@media[^{]*\{/.exec(sheet.slice(i)) : null;
    if (!at) {
      outside += sheet[i++];
      continue;
    }
    let depth = 1;
    let end = i + at[0].length;
    for (; depth > 0 && end < sheet.length; end++) {
      if (sheet[end] === "{") depth++;
      if (sheet[end] === "}") depth--;
    }
    if (depth) throw new Error("a block left open");
    media.push({ query: at[0].slice(0, -1).trim(), body: sheet.slice(i + at[0].length, end - 1) });
    i = end;
  }
  return { media, outside };
}

// a nested block's body, cut at its own closing brace
function blockOf(piece: string, head: string): string {
  const start = piece.indexOf(head);
  if (start < 0) throw new Error(`no block: ${head}`);
  const from = piece.indexOf("{", start) + 1;
  let end = from;
  for (let depth = 1; depth > 0; end++) {
    if (end >= piece.length) throw new Error("a block left open");
    if (piece[end] === "{") depth++;
    if (piece[end] === "}") depth--;
  }
  return piece.slice(from, end - 1);
}
// what the one rule with this selector list declares, in a piece of a sheet (exactly one such rule, or it throws)
function rule(piece: string, selector: string): Record<string, string> {
  const found = [...piece.matchAll(/([^{}]+)\{([^{}]*)\}/g)].filter(
    (m) => m[1]!.trim().replace(/\s+/g, " ") === selector,
  );
  if (found.length !== 1) throw new Error(`${found.length} rules for ${selector}`);
  return Object.fromEntries(
    found[0]![2]!
      .split(";")
      .map((d) => d.trim())
      .filter(Boolean)
      .map((d) => [d.slice(0, d.indexOf(":")).trim(), d.slice(d.indexOf(":") + 1).trim()]),
  );
}
const plain = (path: string) => read(path).replace(/\/\*[\s\S]*?\*\//g, "");
// the selector lists of every rule of a sheet that declares this property, as written
const declaring = (sheet: string, property: string) =>
  [...sheet.matchAll(/([^{}]+)\{([^{}]*)\}/g)]
    .filter((m) => m[2]!.split(";").some((d) => d.slice(0, d.indexOf(":")).trim() === property))
    .map((m) => m[1]!.trim().replace(/\s+/g, " "));
const C = ':root[data-density="compact"]';
// a length in px: rem and em at the size they are read at
const px = (value: string, em = 16) => parseFloat(value) * (/r?em$/.test(value) ? em : 1);

describe("density.css scope", () => {
  it('every selector of every rule starts at :root[data-density="compact"]', () => {
    expect(selectors.length).toBeGreaterThan(30);
    // :where(:root[data-density="compact"] …) is the same gate with no weight (a page title's rule)
    for (const list of selectors)
      for (const sel of list.split(","))
        expect(sel.trim(), sel).toMatch(/^(?::where\()?:root\[data-density="compact"\]/);
  });
  it("forces nothing: no !important", () => {
    expect(css).not.toMatch(/!important/);
  });
  it("is a stylesheet the SPA imports", () => {
    expect(read("../main.tsx")).toMatch(/^import "\.\/styles\/density\.css";/m);
  });
  it("dense tree rows only where the Projects tree is a table: above the width projects.css turns it into cards", () => {
    // a card (a flex row) given a table row's height is lower than what it holds and draws over the next card
    const cards =
      /@media \(max-width: (\d+)px\) \{(?:(?!\n\}\n)[\s\S])*?table\.tree tr\.repo,\s*table\.tree tr\.folder \{\s*display: flex;/.exec(
        read("../styles/projects.css"),
      );
    expect(cards).not.toBeNull();
    const { media, outside } = cut(css);
    const table = `@media (min-width: ${Number(cards![1]) + 1}px)`;
    const wide = media.filter((m) => m.query === table);
    expect(wide).toHaveLength(1);
    expect(wide[0]!.body).toMatch(
      /table\.data\.tree td,\s*:root\[data-density="compact"\] table\.data\.tree th \{\s*padding-top: 3px;\s*padding-bottom: 3px;/,
    );
    expect(wide[0]!.body).toMatch(/table\.data\.tree tr\.repo \{\s*height: 27px;/);
    // everywhere else — outside any block and in every other block — no rule sizes a row or a cell the tree has: a
    // rule for tables leaves the tree out by name (table.data:not(.tree)) or names another table; the launch
    // controls are not a cell (their own pin: "density.css and a finger")
    const sizes = /(?:^|[;{\s])(?:padding(?:-[a-z]+)?|height|min-height|line-height):/;
    const treeCanMatch = /table\.(?:data|tree)\b|(?:^|[\s>+~(])(?:tr|td|th)(?![\w-])/;
    const leavesItOut = /:not\(\.tree\)|\.ak-launch |table\.(?!data\b|tree\b)[\w-]+/;
    let sized = 0;
    for (const part of [outside, ...media.filter((m) => m.query !== table).map((m) => m.body)])
      for (const m of part.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
        if (!sizes.test(m[2]!)) continue;
        for (const sel of m[1]!.split(",").filter((s) => treeCanMatch.test(s))) {
          sized++;
          expect(sel.trim(), sel).toMatch(leavesItOut);
        }
      }
    expect(sized).toBeGreaterThan(2); // the reader does find them: the other tables' cells, the launch controls
  });
});

describe("density.css titles", () => {
  it("a page's title weighs no more than a bare h1: a page's own title rule and rendered markdown keep theirs", () => {
    // heavier, it took the report's headline from 26px to 17px, a markdown heading with it, and gave the head rows
    // that set their title's margin to 0 (Usage, Dictation, Agent rules) 14px of it back
    const titles = selectors
      .flatMap((list) => list.split(","))
      .map((s) => s.trim())
      .filter((s) => /(?:^|[\s>+~(])h1(?![\w-])/.test(s));
    expect(titles).toEqual([':where(:root[data-density="compact"] main.wrap) h1:where(:not(.md h1))']);
  });
});

describe("density.css surfaces", () => {
  it("come through the skin's tokens alone: no rule here gives a surface a shadow or a radius of its own", () => {
    expect(css).toMatch(
      /:root\[data-density="compact"\]\[data-skin\] \{[^}]*--radius-card: var\(--radius-ctl-sm\);[^}]*--shadow-card: 0 0 0 1px var\(--line\);/,
    );
    // a rule on .card would outweigh what a page draws on a card with a shadow (a failed report's stripe, the ring of
    // an unsaved card), and one on the rail would round the drawer's corners at the screen's edge
    const surface = /(?:\.card|table\.data|\.td-panel|\.agents)$/;
    let drawn = 0;
    for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
      if (!/(?:^|[;\s])(?:box-shadow|border-radius):/.test(m[2]!)) continue;
      drawn++;
      for (const sel of m[1]!.replace(/@media[^{]*\{/g, "").split(",")) expect(sel.trim(), sel).not.toMatch(surface);
    }
    expect(drawn).toBeGreaterThan(2); // the reader does find the rules that draw (a launch control's outline)
  });
});

describe("density.css and a finger", () => {
  it("a row's launch controls are smaller under a mouse only", () => {
    const small = [
      ...css.matchAll(/(@media [^{]+)\{\s*:root\[data-density="compact"\] table\.tree \.ak-launch \.btn \{\s*padding/g),
    ];
    expect(small.map((m) => m[1]!.trim())).toEqual(["@media (min-width: 901px) and (pointer: fine)"]);
    expect(css.match(/table\.tree \.ak-launch \.btn \{\s*padding/g)).toHaveLength(1); // and nowhere else
  });
});

describe("density.css and the agents rail", () => {
  it("the waiting dock is the rail's width where the rail is a column — the dock alone, its sheet keeps its own", () => {
    const agents = read("../styles/agents.css");
    const rail = /\.shell \{[^}]*grid-template-columns: minmax\(0, 1fr\) (\d+)px;/.exec(agents);
    const drawer = /@media \(max-width: (\d+)px\) \{\s*\.shell \{\s*grid-template-columns: minmax\(0, 1fr\);/.exec(
      agents,
    );
    expect(rail).not.toBeNull();
    expect(drawer).not.toBeNull();
    const dock = new RegExp(
      `@media \\(min-width: ${Number(drawer![1]) + 1}px\\) \\{\\s*:root\\[data-density="compact"\\] \\.waiting-widget \\.ww-bar \\{\\s*width: ${rail![1]}px;`,
    );
    expect(css).toMatch(dock);
    expect(css).not.toMatch(/\.waiting-widget \{[^}]*width:/); // the widget's own box holds the sheet too
    expect(css).not.toMatch(/\.ww-panel/);
  });
});

describe("density.css and the dock's shares", () => {
  it("a share shows what fits: the count and the word whole, then the faces that have room", () => {
    expect(css).toMatch(/\.waiting-widget \.ww-seg \{\s*flex: 1 1 0;\s*min-width: 0;/); // equal shares of the dock
    expect(css).toMatch(/\.waiting-widget \.ww-lab \{\s*flex: none;/); // the word is never cut
    // the faces: the one thing that may shrink, and a face with no room is on a line the stack does not show
    const stack = /\.waiting-widget \.ww-stack \{([^}]*)\}/.exec(css)![1]!;
    expect(stack).toMatch(/flex: 0 1 auto;/);
    expect(stack).toMatch(/flex-wrap: wrap;/);
    expect(stack).toMatch(/overflow: hidden;/);
    const [gap, height, pad] = ["row-gap", "height", "padding"].map((p) =>
      Number(new RegExp(`${p}: (\\d+)px;`).exec(stack)![1]),
    );
    const face = Number(/\.ww-stack::before \{\s*content: "";\s*height: (\d+)px;/.exec(css)![1]);
    expect(face).toBe(height! - 2 * pad!); // the first line is a face tall, whatever is on it
    expect(pad! + face + gap!).toBeGreaterThanOrEqual(height!); // the second line starts under the stack's box
    // the face's size is the widget's own (components/Waiting.tsx)
    expect(read("../components/Waiting.tsx")).toMatch(
      new RegExp(`<ProjectIcon slug=\\{p\\.slug\\} icon=\\{p\\.icon\\} size=\\{${face}\\}`),
    );
  });
  it("three kinds at once have no room for the words: the counts and the faces", () => {
    expect(css).toMatch(/\.ww-plate:has\(> \.ww-seg ~ \.ww-seg ~ \.ww-seg\) \.ww-lab \{\s*display: none;/);
  });
});

describe("density.css on a phone", () => {
  // the header's children (components/Layout.tsx); the spacer between them is not drawn there
  const CHILDREN = [
    ".brand",
    "nav",
    ".search-trigger",
    ".conn",
    ".cz-switch",
    ".agents-toggle",
    "[data-auth-launcher]",
    ".settings",
  ];
  const phone = /@media \(max-width: 600px\) \{([\s\S]*?)\n\}\n/.exec(css)![1]!;
  const cell = (child: string) =>
    new RegExp(
      `:root\\[data-density="compact"\\] \\.top ${child.replace(/[.[\]]/g, "\\$&")} \\{[^}]*grid-area: (\\d+) \\/ (\\d+)`,
    ).exec(phone);
  it("the header is a grid of two rows: brand and controls, then the tabs and the search", () => {
    expect(phone).toMatch(/\.top \.in \{\s*display: grid;/);
    expect(phone).toMatch(/\.top \.spacer \{\s*display: none;/);
    const rows = Object.fromEntries(CHILDREN.map((c) => [c, Number(cell(c)?.[1])]));
    expect(rows).toEqual({
      ".brand": 1,
      ".cz-switch": 1,
      ".agents-toggle": 1,
      "[data-auth-launcher]": 1,
      ".settings": 1,
      nav: 2,
      ".search-trigger": 2,
      ".conn": 3, // not always there (a remote host's name, "reconnecting"): a row of its own, the two above stay
    });
  });
  it("every child of the header has a cell of its own: none is left for the grid to place", () => {
    // a child the grid places takes the next free cell — and sent the one after it to a row of its own
    const cells = CHILDREN.map((c) => cell(c)?.slice(1, 3).join("/"));
    expect(cells).not.toContain(undefined);
    expect(new Set(cells).size).toBe(CHILDREN.length);
    const drawn = [...read("../components/Layout.tsx").matchAll(/<header className="top"[\s\S]*?<\/header>/g)];
    expect(drawn).toHaveLength(1);
    // what the header holds, as written: a new child there needs its cell here
    const held = [...drawn[0]![0].matchAll(/^ {10}<(\w+)(?: className="([\w -]+)"| (data-[\w-]+))?/gm)].map(
      (m) => m[3] ?? (m[2] ? `${m[1]}.${m[2].split(" ").at(-1)}` : m[1]),
    );
    // and every child is written as a tag at that depth: one that came from an expression ({update && <Chip />})
    // would not be read above, and the grid would place it where it likes
    const depth = drawn[0]![0].split("\n").filter((line) => /^ {10}\S/.test(line));
    expect(depth.filter((line) => !/^ {10}(?:<\/?\w|\/?>)/.test(line))).toEqual([]);
    expect(held).toEqual([
      "Link.brand",
      "NavBar",
      "Search",
      "span.spacer",
      "ConnectionBadge",
      "CustomizeSwitch",
      "button", // the agents toggle
      "data-auth-launcher",
      "Settings",
    ]);
  });
});

describe("density.css and Today's tiles", () => {
  const tiles = plain("../styles/tiles.css");
  const top = cut(css).outside;
  // the comfortable tile, as tiles.css draws it: a head, the graph, a note of one line, a gap between each
  const small = px(/--t-small: (\d+px);/.exec(tiles)![1]!);
  const line = Number(rule(tiles, ".t-note")["line-height"]);
  const gaps = 2 * px(rule(tiles, ".tiles > .tile")["row-gap"]!);
  const comfortable = px(rule(tiles, ".t-head").height!) + px(rule(tiles, ".t-graph").height!) + small * line + gaps;
  const figure = px(rule(top, `${C} .tiles .t-val`)["font-size"]!) * Number(rule(tiles, ".t-val")["line-height"]);
  const graph = px(rule(top, `${C} .tiles .t-graph`).height!);
  // the narrow tiles' block: where tiles.css sets four to a row, in a band under 640px
  const two = /@media \(max-width: (\d+)px\) \{\s*\.tiles \{\s*grid-template-columns: repeat\(2,/.exec(tiles);
  const four = cut(css).media.filter((m) => m.query === `@media (min-width: ${Number(two![1]) + 1}px)`);
  const narrow = blockOf(four.map((m) => m.body).join("\n"), "@container tiles (max-width: 639px)");

  it("the band is the container its tiles are set by", () => {
    expect(rule(top, `${C} .tiles`).container).toBe("tiles / inline-size");
    expect(css.match(/@container/g)).toHaveLength(1);
  });
  it("a wide tile is the comfortable one, lower: the figure's line still fits its head, the graph is lower", () => {
    const head = px(rule(top, `${C} .tiles .t-head`).height!);
    expect(head).toBeGreaterThanOrEqual(figure);
    expect(head).toBeLessThan(px(rule(tiles, ".t-head").height!));
    expect(graph).toBeLessThan(px(rule(tiles, ".t-graph").height!));
    expect(head + graph + small * line + gaps).toBeLessThan(comfortable);
    // and its label and note are tiles.css's own, one line each: what resets them is for narrow tiles alone
    const parts = /\.t-(?:label|note|pair|dot)\b/g;
    expect(css.match(parts)!.length).toBe(narrow.match(parts)!.length);
  });
  it("a narrow tile stands the label over the figure and the note's two pairs under each other", () => {
    expect(rule(narrow, `${C} .tiles .t-head`)).toEqual({ "flex-wrap": "wrap", height: "auto" });
    expect(rule(narrow, `${C} .tiles .t-label`)).toEqual({ flex: "1 0 100%", "line-height": "1.2" });
    expect(rule(narrow, `${C} .tiles .t-dot`)).toEqual({ display: "none" });
  });
  it("nothing is drawn past a tile: a label or a pair wider than its tile is cut inside it, with the mark of a cut", () => {
    // the label is tiles.css's own, on one line and cut — a label left to draw over its tile's edge ("PRS MERGED" in
    // the fourth of a 352px band, 8px; "PR FUSIONADOS", 31px) crossed the card's padding to the next widget
    expect(rule(tiles, ".t-label")).toMatchObject({
      "white-space": "nowrap",
      overflow: "hidden",
      "text-overflow": "ellipsis",
      "min-width": "0",
    });
    expect(declaring(css, "overflow").filter((sel) => /\.t-(?:label|head|val)\b/.test(sel))).toEqual([]);
    // a pair is a block: the note's own ellipsis marks nothing inside a child block, so each pair carries its own
    expect(rule(narrow, `${C} .tiles .t-pair`)).toEqual({
      display: "block",
      overflow: "hidden",
      "text-overflow": "ellipsis",
      "white-space": "nowrap",
    });
    expect(css.match(/overflow: visible/g)).toBeNull();
  });
  it("a tile's height comes from how it is set, never from its figures: the note is two lines there, always", () => {
    expect(rule(narrow, `${C} .tiles .t-note`).height).toBe(`${2 * line}em`);
    // the label has a line of its own whatever the figure says, so the head is two lines: the label's and the figure's
    const label = small * Number(rule(narrow, `${C} .tiles .t-label`)["line-height"]);
    const tile = label + figure + graph + 2 * small * line + gaps;
    // a line more of label and one more of note, on a lower graph: 15px over the comfortable tile at the most
    expect(tile - comfortable).toBeGreaterThan(0);
    expect(tile - comfortable).toBeLessThanOrEqual(15);
  });
});

describe("density.css and table heads", () => {
  it("small capitals for every table but the boards table: its heads are its columns' chips", () => {
    expect(selectors.filter((sel) => /\bthead th$/.test(sel))).toEqual([`${C} table.data:not(.kb-boards) thead th`]);
    // and no other rule here puts a head in capitals: one that named every th would reach the boards table's too
    expect(declaring(css, "text-transform")).toEqual([`${C} .td-h h2`, `${C} table.data:not(.kb-boards) thead th`]);
    const projects = read("../routes/Projects.tsx");
    expect(projects).toContain('<table className="data kb-boards">');
    expect(projects).toMatch(/<th className="n" key=\{c\.key\}>\s*<span className=\{`kb-pill /);
  });
});

describe("density.css and the fixed corners", () => {
  it("the repo label is its mark, in a box the label's height, from the width app.css stops drawing it alone", () => {
    const app = cut(plain("../../../public/static/app.css"));
    const alone = app.media.filter((m) => /\.repo-link span \{\s*display: none;/.test(m.body));
    expect(alone.map((m) => m.query)).toEqual(["@media (max-width: 640px)"]);
    const blocks = cut(css).media.filter((m) => m.body.includes(".repo-link"));
    expect(blocks.map((m) => m.query)).toEqual(["@media (min-width: 641px)"]);
    expect(css.match(/\.repo-link\b/g)).toHaveLength(blocks[0]!.body.match(/\.repo-link\b/g)!.length);
    // the label's own padding above and under the mark, on every side: no size of its own, so no taller than the label
    const label = rule(app.outside, ".repo-link").padding!.split(" ");
    expect(label).toHaveLength(2);
    expect(rule(blocks[0]!.body, `${C} .repo-link`)).toEqual({ padding: label[0] });
    expect(rule(blocks[0]!.body, `${C} .repo-link span`)).toEqual({ display: "none" });
  });
  it("the rail's filter row is one row of chips: the button in it has their corners", () => {
    const top = cut(css).outside;
    const chips = rule(top, `${C} .chip, ${C} .tag`)["border-radius"];
    expect(rule(top, `${C} .ag-filter .reap-btn`)).toEqual({ "border-radius": chips });
    expect(read("../components/Reap.tsx")).toContain('className="btn small reap-btn"');
    // inside the row: nothing closes it between its opening and the button (the row holds buttons alone)
    expect(read("../components/Agents.tsx")).toMatch(/<div className="ag-filter"(?:(?!<\/div>)[^])*?<ReapButton \/>/);
  });
});

describe("density.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(5);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$/);
  });
  it("uses only tokens both base skins define (or app.css's radius / shadow derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:radius-[a-z-]+|shadow-[a-z-]+)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(5);
    for (const t of used) {
      if (derived.test(t)) continue;
      expect(light, `skins/light.yml ${t}`).toContain(`"${t}":`);
      expect(dark, `skins/dark.yml ${t}`).toContain(`"${t}":`);
    }
  });
  it("never follows the system colour scheme (skins are [data-skin])", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
});
