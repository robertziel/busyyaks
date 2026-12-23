// touch.css read as written — a finger's targets. Every rule is under (pointer: coarse), so a mouse keeps each
// control's exact box; a touch box is never drawn (the file sets sizes and positions, nothing that paints); every
// control it sizes answers on 24px or more, its padding taken back or meant to take room; and no box reaches a
// neighbour's face. No layout engine here: what a control draws without this file is a figure measured in a browser
// (FACES, WIDE), so is the free room around it (ROOM), and so is what a finger reaches in the end (the change's
// CHANGELOG line).
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const read = (path: string) => readFileSync(new URL(path, import.meta.url), "utf8");
const bare = (css: string) => css.replace(/\/\*[\s\S]*?\*\//g, "");
const css = bare(read("../styles/touch.css"));

// nested: the @rule lines a rule stands under, inside its block
type Rule = { selectors: string[]; decls: Record<string, string>; nested?: string };
// query: a block's @rule line — "" for a rule at the stylesheet's top level, a block of its own
type Block = { query: string; rules: Rule[] };
type Sides = { top: number; right: number; bottom: number; left: number };

// what a stylesheet holds at one depth: the text before each "{" and what its braces hold
function pieces(text: string): { head: string; body: string }[] {
  const out: { head: string; body: string }[] = [];
  let depth = 0;
  let start = 0;
  let open = 0;
  for (let i = 0; i < text.length; i++) {
    if (text[i] === "{" && depth++ === 0) open = i;
    if (text[i] === "}" && --depth === 0) {
      out.push({ head: text.slice(start, open).trim(), body: text.slice(open + 1, i) });
      start = i + 1;
    }
  }
  if (text.slice(start).trim()) throw new Error("text after the last block");
  return out;
}
const declsOf = (body: string): Record<string, string> =>
  Object.fromEntries(
    body
      .split(";")
      .map((d) => d.trim())
      .filter(Boolean)
      .map((d) => [d.slice(0, d.indexOf(":")).trim(), d.slice(d.indexOf(":") + 1).trim()]),
  );
const ruleOf = (head: string, body: string, nested?: string): Rule => ({
  selectors: head.split(",").map((s) => s.trim()),
  decls: declsOf(body),
  ...(nested ? { nested } : {}),
});
// the rules of a block, the ones under an @rule inside it too — each with the @rule lines it stands under
function rulesOf(body: string, nested?: string): Rule[] {
  return pieces(body).flatMap(({ head, body: inner }) =>
    head.startsWith("@") ? rulesOf(inner, nested ? `${nested} ${head}` : head) : [ruleOf(head, inner, nested)],
  );
}
// a stylesheet as its top-level blocks: an @media (or an @container) with its rules, or one rule on its own
function blocks(sheet: string): Block[] {
  return pieces(sheet).map(({ head, body }) =>
    head.startsWith("@") ? { query: head, rules: rulesOf(body) } : { query: "", rules: [ruleOf(head, body)] },
  );
}
const styles = (name: string) => blocks(bare(read(`../styles/${name}.css`)));
// the one rule of a stylesheet that sets a property for a selector, under a query ("": at its top level) — one
// exactly, wherever it stands in its block
function rule(all: Block[], query: string | RegExp, selector: string, prop: string): { query: string; value: string } {
  const found = all
    .filter((b) => (typeof query === "string" ? b.query === query : query.test(b.query)))
    .flatMap((b) =>
      b.rules
        .filter((r) => r.selectors.includes(selector) && prop in r.decls)
        .map((r) => ({ query: b.query, value: r.decls[prop]! })),
    );
  if (found.length !== 1) throw new Error(`${selector} { ${prop} } under ${String(query)}: ${found.length} rules`);
  return found[0]!;
}
const said = (all: Block[], selector: string, prop: string, query: string | RegExp = "") =>
  rule(all, query, selector, prop).value;
const width = (query: string) => Number(/-width: (\d+)px\)/.exec(query)![1]);

// a length in px: "3px", "-8px", "0.5px", "0"
function len(v: string): number {
  const m = /^(-?\d+(?:\.\d+)?)px$/.exec(v);
  if (!m && v !== "0") throw new Error(`not a px length: ${v}`);
  return m ? Number(m[1]) : 0;
}
// a pair of lengths — a padding-block's over and under, a gap's rows and columns — as [first, second]
function pair(v: string | undefined): [number, number] {
  const l = (v ?? "0").split(" ").map(len);
  return [l[0]!, l[1] ?? l[0]!];
}
// an inset as how far it reaches out of its control, side by side
function reach(v: string | undefined): Sides {
  const l = (v ?? "0").split(" ").map((x) => (len(x) === 0 ? 0 : -len(x)));
  const top = l[0]!;
  const right = l[1] ?? top;
  return { top, right, bottom: l[2] ?? top, left: l[3] ?? right };
}

const sheet = blocks(css);
const rules = sheet.flatMap((b) => b.rules);
function block(query: string): Block {
  const found = sheet.filter((b) => b.query === query);
  if (found.length !== 1) throw new Error(`${query}: ${found.length} blocks`);
  return found[0]!;
}
// what a block says for one selector, its rules there merged
const says = (b: Block, selector: string) =>
  b.rules
    .filter((r) => r.selectors.includes(selector))
    .reduce<Record<string, string>>((all, r) => ({ ...all, ...r.decls }), {});
// a control's padding over and under it, and its own box's (::after) reach
const padding = (b: Block, selector: string) => pair(says(b, selector)["padding-block"]);
const box = (b: Block, selector: string) => reach(says(b, `${selector}::after`).inset);

const today = styles("today");
const density = styles("density");
const projects = styles("projects");
const COMPACT = ':root[data-density="compact"]';
const UP_TO = /^@media \(max-width: \d+px\)$/;
// the widths the page stylesheets change a layout at: the tree is cards up to (projects.css), Today's lists are
// two lines a row up to (today.css), the compact density sets tables tighter from (density.css)
const CARDS = width(rule(projects, UP_TO, "table.tree tr.repo", "display").query);
const FOLD = width(rule(today, UP_TO, ".td-log li", "grid-template-columns").query);
const TIGHT = width(rule(density, /^@media \(min-width: \d+px\)$/, `${COMPACT} .top .in`, "padding-top").query);
const ANY = "@media (pointer: coarse)";
const Q = {
  any: ANY,
  rows: `${ANY} and (max-width: ${TIGHT - 1}px)`, // tables with a phone's rows
  cards: `${ANY} and (max-width: ${CARDS}px)`, // the tree as cards
  table: `${ANY} and (min-width: ${CARDS + 1}px)`, // … as a table
  lines: `${ANY} and (min-width: ${FOLD + 1}px)`, // Today's lists, one line a row
  phone: `${ANY} and (max-width: ${FOLD}px)`, // … two lines
};

const LEAST = 24; // px a finger's target is tall, at the least
// Every control this file sizes, block by block: [selector, what it draws without this file, how its padding is
// meant]. The figure is px as Chromium lays the control out with the font the app ships — a line is its font-size ×
// line-height, a link in a line of text the font's own box (15 / 16 / 17px at 12 / 13 / 14px) — the lowest there is
// on a 360px phone to a 1180px tablet, in both densities: its content where this file pads it, else its whole box.
// The padding is one of
//   "back"    taken back by the same negative margin: its box grows, nothing moves;
//   "real"    stacked with no room between, or one of a line of chips: its row grows with it;
//   "inline"  a link in a line of text: its padding moves nothing;
//   "none"    a box of its own (::after) only.
type Padding = "back" | "real" | "inline" | "none";
const FACES: Record<string, [selector: string, drawn: number, padding: Padding][]> = {
  [Q.any]: [
    [".td-week a", 22.1, "real"],
    [".td-chip", 19.2, "real"],
    [".td-more", 19.2, "real"],
    [".td-rest", 19.2, "real"],
    [".td-h-r > a", 18.1, "none"],
    [".td-toggle", 18.1, "none"],
    [".ag-filter .chip", 22.5, "none"],
    [".ag-gl > .pname", 17.4, "back"],
    [".ag-cardlinks .ag-card", 17.4, "real"],
    [".ag-rev > a", 17.4, "back"],
    [".ag-links .copychip", 18.3, "real"],
    [".ag-links > .termlink", 17.4, "real"],
    [".lane-quiet .lane-main", 18.1, "back"],
    [".lane-quiet .lane-kebab", 22, "none"],
    ["table.kb-boards td > a", 16, "inline"],
    [".mc-tool", 19.6, "back"],
    [".mc-sort", 18.1, "back"],
    [".inst-secret label", 19, "back"],
    [".us-type > .us-l2 > .copychip", 18.1, "back"],
    [".us-project > .us-cardline .us-clip", 18.1, "back"],
    [".us-groups .us-key", 19.6, "back"],
    [".us-sortbtn", 18.1, "back"],
    [".ar-order li > a", 15, "inline"],
    [".rc-toggle", 19.6, "back"],
    [".c-subject > a", 16, "inline"],
    [".report-bar .crumb", 18.8, "back"],
    [".report-head-main h3 > a", 17, "inline"],
    [".dic-history > summary", 18.8, "back"],
  ],
  [Q.rows]: [["table.kb-boards td > a", 16, "inline"]],
  [Q.cards]: [
    ["table.tree .ak-launch .btn", 23.3, "none"],
    ["table.tree .ak-launch-menu-wrap > .btn", 23.3, "none"],
    ["table.tree td.name .pname", 17.5, "back"],
    ["table.tree td.tmux a.badge", 17.8, "real"],
  ],
  [Q.table]: [
    ["table.tree td.name .pname", 17.5, "back"],
    ["table.tree .ak-launch .btn", 23.3, "none"],
    ["table.tree .ak-launch-menu-wrap > .btn", 23.3, "none"],
    ["table.tree td.tmux a.badge", 17.8, "none"],
  ],
  [Q.lines]: [
    [".td-log .td-log-repo", 18, "back"],
    [".today .merged-prs .mpr-repo", 18, "back"],
    [".today .merged-prs .mpr-n", 18, "back"],
    [".td-log .td-log-s > a", 16, "inline"],
  ],
  [Q.phone]: [
    [".td-log .td-log-repo", 18, "back"],
    [".td-log .td-log-s > a", 16, "inline"],
    [".today .merged-prs .mpr-repo", 18, "back"],
    [".today .merged-prs .mpr-n", 18, "back"],
  ],
};
// … and what carries one of them: a row that grows for its link, or the box that cuts a control (overflow) and so
// grows by the same
const CARRIERS: Record<string, [selector: string, padding: Padding][]> = {
  [Q.any]: [
    [".us-type > .us-l2", "back"],
    [".us-project > .us-cardline", "back"],
    [".ar-order li", "real"],
  ],
  [Q.cards]: [["table.tree tr.repo td.name", "back"]],
  [Q.lines]: [[".td-log .td-log-s", "back"]],
  [Q.phone]: [
    [".td-log li", "real"],
    [".td-log .td-log-s", "real"],
  ],
};
const faces = (b: Block) => FACES[b.query] ?? [];
const drawn = (b: Block, selector: string) => {
  const face = faces(b).find(([s]) => s === selector);
  if (!face) throw new Error(`${selector} is not in the table under ${b.query}`);
  return face[1];
};
// the height a control answers on: what it draws, its padding, its own box
function answers(b: Block, selector: string): number {
  const [over, under] = padding(b, selector);
  const own = box(b, selector);
  return drawn(b, selector) + over + under + own.top + own.bottom;
}

// How wide the narrowest of each is drawn — the ones this file widens, by a box or by padding sideways: px, measured
// the same way.
const WIDE: Record<string, [selector: string, drawn: number][]> = {
  [Q.any]: [
    [".td-h-r > a", 28.8],
    [".td-toggle", 46.2],
    [".today .merged-prs .mpr-n", 13.9], // "#1": two characters of the mono face at 12px ("#12" is 20.9)
    [".lane-quiet .lane-kebab", 24],
    ["table.kb-boards td > a", 14.9], // a two-letter name
    [".us-type > .us-l2 > .copychip", 13], // its glyph
  ],
  [Q.cards]: [
    ["table.tree .ak-launch-menu-wrap > .btn", 22],
    ["table.tree td.tmux a.badge", 28.1],
  ],
  [Q.table]: [
    ["table.tree .ak-launch-menu-wrap > .btn", 22],
    ["table.tree td.tmux a.badge", 28.1],
  ],
};
// The free room around each control that answers past what it draws: px from its face to the next control's face —
// over it, right of it, under it, left of it — the least there is at 360, 390, 820, 1180 and 1440px in both
// densities, at the widths its rule is the one in effect. FREE: no control within 40px, as far as was looked. 0: a
// side its rule takes nothing on — a reach there starts with its measurement.
const FREE = 40;
type Room = [over: number, right: number, under: number, left: number];
const ROOM: Record<string, Record<string, Room>> = {
  [Q.any]: {
    ".td-chip": [4, 0, 4, 0],
    ".td-more": [6, 0, 4, 0],
    ".td-rest": [6, 0, 4, 0],
    ".td-h-r > a": [FREE, 10, 18.8, FREE],
    ".td-toggle": [FREE, FREE, 35.2, 10],
    ".today .merged-prs .mpr-n": [0, FREE, 0, 8],
    ".ag-filter .chip": [8, 0, 8, 0],
    ".ag-gl > .pname": [8, 0, 11.3, 0],
    ".ag-rev > a": [12, 0, 12, 0],
    ".lane-quiet .lane-main": [17.8, 0, 12.9, 0],
    ".lane-quiet .lane-kebab": [14, 16, 11, 7],
    "table.kb-boards td > a": [9.8, FREE, 9.8, FREE],
    ".mc-tool": [15, 0, 15, 0],
    ".mc-sort": [FREE, 0, FREE, 0],
    ".inst-secret label": [4, 0, 19.3, 0],
    ".us-type > .us-l2 > .copychip": [34.5, 8, 34.5, FREE],
    ".us-project > .us-cardline .us-clip": [31.5, 0, 31.5, 0],
    ".us-groups .us-key": [15, 0, 15, 0],
    ".us-sortbtn": [FREE, 0, FREE, 0],
    ".ar-order li > a": [13.1, 0, 13.1, 0],
    ".rc-toggle": [FREE, 0, FREE, 0],
    ".c-subject > a": [FREE, 0, FREE, 0],
    ".report-bar .crumb": [FREE, 0, FREE, 0],
    ".report-head-main h3 > a": [FREE, 0, FREE, 0],
    ".dic-history > summary": [FREE, 0, FREE, 0],
  },
  [Q.rows]: { "table.kb-boards td > a": [17.8, 0, 17.8, 0] },
  [Q.cards]: {
    "table.tree .ak-launch .btn": [8, 0, 17, 0],
    "table.tree .ak-launch-menu-wrap > .btn": [8.5, 4, 17, 0],
    "table.tree td.name .pname": [17, 0, 29.3, 0],
    "table.tree td.tmux a.badge": [29.3, FREE, 8, FREE],
  },
  [Q.table]: {
    "table.tree td.name .pname": [8.5, 0, 10.2, 0],
    "table.tree .ak-launch .btn": [7, 0, 7, 0],
    "table.tree .ak-launch-menu-wrap > .btn": [7, 4, 7, 0],
    "table.tree td.tmux a.badge": [FREE, 8, FREE, FREE],
  },
  [Q.lines]: {
    ".td-log .td-log-repo": [11.3, 0, 5.1, 0],
    ".today .merged-prs .mpr-repo": [6.5, 0, 6.5, 0],
    ".today .merged-prs .mpr-n": [6.5, 0, 6.5, 0],
    ".td-log .td-log-s > a": [13.3, 0, 6.9, 0],
  },
  [Q.phone]: {
    ".td-log .td-log-repo": [14.6, 0, 8.1, 0],
    ".td-log .td-log-s > a": [5, 0, 8.5, 0],
    ".today .merged-prs .mpr-repo": [24.5, 0, 24.5, 0],
    ".today .merged-prs .mpr-n": [24.5, 0, 24.5, 0],
  },
};
// the commit log's subject: its link is cut by its line (overflow) — 16px of a 19.5px line (today.css: the row's
// font-size × line-height), 1px of the line over it and 2.5px under, measured
const SUBJECT = { line: ".td-log .td-log-s", link: ".td-log .td-log-s > a", over: 1, drawn: 16, under: 2.5 };
// how far a control answers past what it draws, side by side: its own box, and its padding where that takes no room
// of its own (a "real" one moves its neighbours away instead) — as far as what cuts it lets it
function reached(b: Block, selector: string): Sides {
  const own = box(b, selector);
  const real = faces(b).some(([s, , kind]) => s === selector && kind === "real");
  let [over, under] = real ? [0, 0] : padding(b, selector);
  const [before, after] = pair(says(b, selector)["padding-inline"]);
  if (selector === SUBJECT.link) {
    const line = padding(b, SUBJECT.line);
    [over, under] = [Math.min(over, line[0] + SUBJECT.over), Math.min(under, line[1] + SUBJECT.under)];
  }
  return { top: own.top + over, right: own.right + after, bottom: own.bottom + under, left: own.left + before };
}
// every control of a block that answers past what it draws, on any side (what carries one is no control)
function reaching(b: Block): string[] {
  const carried = (CARRIERS[b.query] ?? []).map(([s]) => s);
  const named = new Set(b.rules.flatMap((r) => r.selectors.map((s) => s.replace(/::after$/, ""))));
  return [...named].filter((s) => !carried.includes(s) && Object.values(reached(b, s)).some((v) => v > 0)).sort();
}

describe("touch.css scope", () => {
  it("every rule is under (pointer: coarse): a mouse keeps each control's exact box", () => {
    expect(rules.length).toBeGreaterThan(20);
    for (const b of sheet) expect(b.query).toMatch(/^@media \(pointer: coarse\)(?: and \(m(?:ax|in)-width: \d+px\))?$/);
  });
  it("its blocks follow the page stylesheets' own layouts: the widths are theirs", () => {
    // any touch screen · tables with a phone's rows, under the width density.css sets them tighter from · the tree
    // as cards up to the width projects.css sets, as a table above · Today's lists one line a row above the width
    // today.css folds them at, two lines from it down
    expect(sheet.map((b) => b.query)).toEqual(Object.values(Q));
    expect(said(projects, "table.tree tr.repo", "display", UP_TO)).toBe("flex");
  });
  it("Today's two lists fold at one width (today.css): one block here serves both", () => {
    expect(width(rule(today, UP_TO, ".today .merged-prs li", "grid-template-columns").query)).toBe(FOLD);
  });
  it("no rule waits on a condition of its own inside its block — the usage feed's container apart", () => {
    const waiting = rules.filter((r) => r.nested);
    expect(waiting.length).toBeGreaterThan(3);
    for (const r of waiting) {
      expect(r.nested, r.selectors.join()).toMatch(/^@container \(min-width: \d+px\)$/);
      for (const s of r.selectors) expect(s).toMatch(/^\.us-/);
    }
  });
  it("forces nothing: no !important", () => {
    expect(css).not.toMatch(/!important/);
  });
  it("is imported over every page stylesheet and the density, under the shared controls", () => {
    const imports = [...read("../main.tsx").matchAll(/^import "\.\/(?:styles|vendor)\/[^"]*?([\w-]+\.css)";/gm)].map(
      (m) => m[1],
    );
    expect(imports.slice(-3)).toEqual(["density.css", "touch.css", "controls.css"]);
  });
});

describe("touch.css sizes", () => {
  const listed = (b: Block) => [
    ...faces(b).map(([s, , kind]) => [s, kind] as const),
    ...(CARRIERS[b.query] ?? []).map(([s, kind]) => [s, kind] as const),
  ];
  it("a known set of controls: each one it sizes is in the table with its figure, and the table names no other", () => {
    expect(Object.keys(FACES)).toEqual(sheet.map((b) => b.query));
    for (const b of sheet) {
      const sized = b.rules
        .filter((r) => "padding-block" in r.decls || "inset" in r.decls)
        .flatMap((r) => r.selectors.map((s) => s.replace(/::after$/, "")));
      expect([...new Set(sized)].sort(), b.query).toEqual(
        listed(b)
          .map(([s]) => s)
          .sort(),
      );
    }
  });
  it(`every one answers on ${LEAST}px or more: what it draws, its padding, its own box`, () => {
    for (const b of sheet)
      for (const [s] of faces(b)) expect(answers(b, s), `${b.query} ${s}`).toBeGreaterThanOrEqual(LEAST);
  });
  it(`every one it widens answers on ${LEAST}px or more sideways too: what the narrowest draws, and both its sides`, () => {
    let widened = 0;
    for (const b of sheet) {
      const wide = WIDE[b.query] ?? [];
      const sideways = reaching(b).filter((s) => reached(b, s).left + reached(b, s).right > 0);
      expect(wide.map(([s]) => s).sort(), b.query).toEqual(sideways);
      for (const [s, narrowest] of wide) {
        const r = reached(b, s);
        expect(narrowest + r.left + r.right, `${b.query} ${s}`).toBeGreaterThanOrEqual(LEAST);
        widened++;
      }
    }
    expect(widened).toBeGreaterThan(5);
  });
  it("padding is taken back by a margin, or meant to take room: each rule the way the table says", () => {
    for (const b of sheet)
      for (const [s, kind] of listed(b)) {
        const d = says(b, s);
        expect("padding-block" in d, `${b.query} ${s} is padded`).toBe(kind !== "none");
        expect("margin-block" in d, `${b.query} ${s} takes its padding back`).toBe(kind === "back");
      }
  });
  it("what cuts a control grows with it: the same padding, taken back the same way", () => {
    const [general, cards] = [block(Q.any), block(Q.cards)];
    for (const [b, cut, control] of [
      [general, ".us-project > .us-cardline", ".us-project > .us-cardline .us-clip"],
      [cards, "table.tree tr.repo td.name", "table.tree td.name .pname"],
    ] as const)
      expect(says(b, cut), cut).toEqual(says(b, control));
    // the usage table's copy chip: over and under the same way, and sideways it has a box of its own — its line
    // grows by that box's reach, taken back
    const [line, chip] = [".us-type > .us-l2", ".us-type > .us-l2 > .copychip"];
    for (const p of ["padding-block", "margin-block"]) {
      expect(says(general, line)[p], p).toBeDefined();
      expect(says(general, line)[p], p).toBe(says(general, chip)[p]);
    }
    const own = box(general, chip);
    expect([own.top, own.bottom]).toEqual([0, 0]);
    expect(own.left).toBeGreaterThan(0);
    expect(pair(says(general, line)["padding-inline"])).toEqual([own.left, own.right]);
  });
});

describe("touch.css and a neighbour's face", () => {
  const general = block(Q.any);
  it("no control answers past the free room measured around it, on any side", () => {
    expect(Object.keys(ROOM)).toEqual(sheet.map((b) => b.query));
    let sides = 0;
    for (const b of sheet) {
      const room = ROOM[b.query]!;
      expect(Object.keys(room).sort(), b.query).toEqual(reaching(b));
      for (const s of reaching(b)) {
        const [over, right, under, left] = room[s]!;
        const r = reached(b, s);
        for (const [side, taken, free] of [
          ["over", r.top, over],
          ["right", r.right, right],
          ["under", r.bottom, under],
          ["left", r.left, left],
        ] as const) {
          expect(taken, `${b.query} ${s} ${side}`).toBeLessThanOrEqual(free);
          if (taken > 0) sides++;
        }
      }
    }
    expect(sides).toBeGreaterThan(80);
  });
  it("rows of chips stand apart by both their boxes, and a chip's box takes nothing sideways", () => {
    // today.css and agents.css set 4px between two rows; a box reaches further than that, so the rows move apart
    for (const [row, chip, own] of [
      [".td-chips", ".td-chip", today],
      [".ag-filter", ".ag-filter .chip", styles("agents")],
    ] as const) {
      const reached = box(general, chip);
      expect(reached.top).toBeGreaterThan(0);
      expect(says(general, row), row).toEqual({ "row-gap": `${reached.top + reached.bottom}px` });
      expect([reached.left, reached.right], chip).toEqual([0, 0]);
      expect(reached.top + reached.bottom).toBeGreaterThan(pair(said(own, row, "gap"))[0]);
    }
    // the chips' "more" and "N more" stand in the same rows
    for (const s of [".td-more", ".td-rest"]) expect(box(general, s), s).toEqual(box(general, ".td-chip"));
  });
  it("a section head's link and its Hide / Show are a gap apart: their boxes do not meet in it", () => {
    const link = box(general, ".td-h-r > a");
    expect(box(general, ".td-toggle")).toEqual(link);
    expect(link.left + link.right).toBeLessThanOrEqual(len(said(today, ".td-h-r", "gap")));
  });
  it("a card of the tree: every box stays in the room around its own line", () => {
    const cards = block(Q.cards);
    // projects.css: a card's lines are 4px apart with 8px of padding around them, the launch controls' cell has
    // 4px more over it, and two launch controls are 4px apart
    const card = `@media (max-width: ${CARDS}px)`;
    const [gap] = pair(said(projects, "table.tree tr.repo", "gap", card));
    const [over, , under] = said(projects, "table.tree tr.repo", "padding", card).split(" ");
    const [cell] = pair(said(projects, "table.tree tr.repo td.launch", "padding", card).split(" ")[0]);
    const [between] = pair(said(projects, "table.tree .ak-launchbar", "gap"));
    const launch = box(cards, "table.tree .ak-launch .btn");
    expect(launch.top).toBeGreaterThan(0);
    expect(launch.top).toBeLessThanOrEqual(gap + cell);
    expect(launch.bottom).toBeLessThanOrEqual(len(under!));
    expect([launch.left, launch.right]).toEqual([0, 0]);
    // a launcher's menu arrow: the same over and under, and the room up to the next launcher
    const arrow = box(cards, "table.tree .ak-launch-menu-wrap > .btn");
    expect([arrow.top, arrow.bottom, arrow.left]).toEqual([launch.top, launch.bottom, 0]);
    expect(arrow.right).toBeLessThanOrEqual(between);
    // two lines of launch controls stand apart by both their boxes: neither answers on the other's face
    expect(says(cards, "table.tree .ak-launchbar")).toEqual({ "row-gap": `${launch.top + launch.bottom}px` });
    // the name: the card's padding over it, the gap to the next line under it
    const [up, down] = padding(cards, "table.tree td.name .pname");
    expect(up).toBeLessThanOrEqual(len(over!));
    expect(down).toBeLessThanOrEqual(gap);
    // the sessions badge stands on a line between two others: its box is inside the gaps around that line
    const badge = box(cards, "table.tree td.tmux a.badge");
    for (const side of Object.values(badge)) expect(side).toBeLessThanOrEqual(gap);
  });
  it("the tree as a table: a row keeps its boxes to itself, in the lowest row there is", () => {
    const table = block(Q.table);
    // density.css, the compact table: 3px over and under a cell's content — a launch control, 24px on a touch
    // screen, fills the rest of its row; a box that reached further would answer in the next row. Two lines of
    // launch controls in one row are 4px apart (projects.css): a box inside that never covers the other line's face
    const from = `@media (min-width: ${CARDS + 1}px)`;
    const cell = ["padding-top", "padding-bottom"].map((p) =>
      len(said(density, `${COMPACT} table.data.tree td`, p, from)),
    );
    const [between] = pair(said(projects, "table.tree .ak-launchbar", "gap"));
    const launch = box(table, "table.tree .ak-launch .btn");
    expect(launch.top).toBeGreaterThan(0);
    expect(launch.top).toBeLessThanOrEqual(Math.min(cell[0]!, between));
    expect(launch.bottom).toBeLessThanOrEqual(Math.min(cell[1]!, between));
    expect([launch.left, launch.right]).toEqual([0, 0]);
    const arrow = box(table, "table.tree .ak-launch-menu-wrap > .btn");
    expect([arrow.top, arrow.bottom, arrow.left]).toEqual([launch.top, launch.bottom, 0]);
    expect(arrow.right).toBeLessThanOrEqual(between);
    // a name and a badge, also in a row with no launch control — as high as density.css says a row is
    const low = len(said(density, `${COMPACT} table.data.tree tr.repo`, "height", from));
    for (const s of ["table.tree td.name .pname", "table.tree td.tmux a.badge"])
      expect(answers(table, s), s).toBeLessThanOrEqual(low);
  });
  it("Today's lists, one line a row: a link's box is no taller than the lowest row, so two rows' never meet", () => {
    const lines = block(Q.lines);
    // the lowest row: one line of its text (today.css), the compact density's padding over and under it, its rule
    for (const [row, links] of [
      [".td-log li", [".td-log .td-log-repo", ".td-log .td-log-s > a"]],
      [".today .merged-prs li", [".today .merged-prs .mpr-repo", ".today .merged-prs .mpr-n"]],
    ] as const) {
      const compact = `${COMPACT} ${row.replace(".today ", "")}`;
      const line = len(said(today, row, "font-size")) * Number(said(today, row, "line-height"));
      const low =
        line +
        len(said(density, compact, "padding-top")) +
        len(said(density, compact, "padding-bottom")) +
        len(said(today, row, "border-bottom").split(" ")[0]!);
      for (const s of links) expect(answers(lines, s), s).toBeLessThanOrEqual(low);
    }
  });
  it("a phone's Today, two lines a row: the first line's links take the row's padding over them, never more", () => {
    const phone = block(Q.phone);
    // the commit log: this file sets the row's padding, and the repo's box is its line's room on both sides and
    // that padding over it
    const [up, down] = padding(phone, ".td-log .td-log-repo");
    expect(down).toBeGreaterThan(0);
    expect(up - down).toBe(padding(phone, ".td-log li")[0]);
    // … in the compact density too, whose own rule for a row is the stronger one: it leaves the row that much
    expect(len(said(density, `${COMPACT} .td-log li`, "padding-top"))).toBeGreaterThanOrEqual(up - down);
    // merged PRs: the row's padding is the page's — the compact density's is the least — and under the links is
    // the title's line, a text: they are positioned, so they are over it
    const row = ".today .merged-prs li";
    const [over, under] = padding(phone, ".today .merged-prs .mpr-repo");
    expect(over).toBeGreaterThan(0);
    expect(over).toBeLessThanOrEqual(len(said(density, `${COMPACT} .merged-prs li`, "padding-top")));
    expect(under).toBeLessThanOrEqual(len(said(today, row, "font-size")) * Number(said(today, row, "line-height")));
    for (const s of [".today .merged-prs .mpr-repo", ".today .merged-prs .mpr-n"]) {
      expect(padding(phone, s), s).toEqual([over, under]);
      expect(says(phone, s).position, s).toBe("relative");
    }
    // a number's box sideways — on every touch screen: inside the gap between the row's columns, in both layouts
    expect(says(phone, ".today .merged-prs .mpr-n")).not.toHaveProperty("padding-inline");
    const [side] = pair(says(general, ".today .merged-prs .mpr-n")["padding-inline"]);
    expect(side).toBeGreaterThan(0);
    for (const layout of ["", `@media (max-width: ${FOLD}px)`])
      expect(side, layout).toBeLessThanOrEqual(pair(said(today, row, "gap", layout))[1]);
  });
  it("an agent rules file's link is no taller than its line, so two lines' never meet", () => {
    // a line of the order: 18.1px of text (12.5px × the page's line height, measured) and this file's padding
    const LINE = 18.1;
    const [over, under] = padding(general, ".ar-order li");
    expect(answers(general, ".ar-order li > a")).toBeLessThanOrEqual(LINE + over + under);
  });
});

describe("touch.css and the agents panel", () => {
  it("the links line pads its own links, not the pill inside the iTerm chip: that chip is padded once", () => {
    // Copy.tsx: the iTerm chip is a copy chip around a .termlink of its own
    expect(read("../components/Copy.tsx")).toMatch(
      /<CopyChip [^>]*className="itermcopy"[^>]*>\s*<span className="termlink">/,
    );
    expect(rules.flatMap((r) => r.selectors).filter((s) => s.includes(".termlink"))).toEqual([".ag-links > .termlink"]);
  });
});

describe("touch.css and the usage feed", () => {
  it("leaves the copy chip alone where the feed gives it a 44px box: from the same width, the other way", () => {
    // agent-usage.css, in a column up to that width: .us-copy { min-height: 44px; margin-block: -12px } — this file's
    // margins there would undo the feed's own, and every row would be 24px taller
    const usage = styles("agent-usage");
    const narrow = rule(usage, /^@container \(max-width: \d+px\)$/, ".us-copy", "margin-block");
    expect(said(usage, ".us-copy", "min-height", narrow.query)).toBe("44px");
    const wide = `@container (min-width: ${width(narrow.query) + 1}px)`;
    // … and so does every rule of the usage page here — the narrow feed sizes its own controls — and nothing else
    const feed = rules.filter((r) => r.selectors.some((s) => /\.us-/.test(s)));
    expect(feed.length).toBeGreaterThan(3);
    expect(rules.filter((r) => r.nested)).toEqual(feed);
    for (const r of feed) expect(r.nested, r.selectors.join()).toBe(wide);
  });
  it("a row's card is cut twice, by its line and by its own text box: both grow by the same, and the link with them", () => {
    // Feed.tsx: the link holds its text in a block of its own — so the link's box is that block's, and padding on
    // the link itself would be around nothing
    const feed = read("../components/usage/Feed.tsx");
    expect(feed).toMatch(/const clip = <span className="us-clip">/);
    expect(feed).toMatch(/<Link to=\{href\} title=\{text\}>\s*\{clip\}\s*<\/Link>/);
    const grown = rules.filter((r) => r.selectors.some((s) => s.includes(".us-cardline")));
    expect(grown.map((r) => r.selectors)).toEqual([
      [".us-project > .us-cardline", ".us-project > .us-cardline .us-clip"],
    ]);
    expect(Object.keys(grown[0]!.decls).sort()).toEqual(["margin-block", "padding-block"]);
  });
});

describe("touch.css and the commit log", () => {
  it("the subject's link is 24px of its cut line or more, in both layouts", () => {
    // .td-log-s cuts (overflow), and its link with it. The link's own box is 16px of a 19.5px line, 1px of the line
    // over it and 2.5px under (SUBJECT) — so what its padding reaches past those has to be inside the line's own
    // padding
    expect(SUBJECT.over + SUBJECT.drawn + SUBJECT.under).toBe(
      len(said(today, ".td-log li", "font-size")) * Number(said(today, ".td-log li", "line-height")),
    );
    for (const b of [block(Q.lines), block(Q.phone)]) {
      expect(drawn(b, SUBJECT.link)).toBe(SUBJECT.drawn);
      // what answers is what the line lets through of the link's padding (reached), not what the link asks for
      const { top, bottom } = reached(b, SUBJECT.link);
      expect(SUBJECT.drawn + top + bottom, b.query).toBeGreaterThanOrEqual(LEAST);
    }
  });
});

describe("touch.css boxes", () => {
  it("paints nothing: sizes and positions only — no colour, border, shadow or outline", () => {
    const used = new Set(rules.flatMap((r) => Object.keys(r.decls)));
    const sizing = [
      "content",
      "inset",
      "margin-block",
      "margin-inline",
      "padding-block",
      "padding-inline",
      "position",
      "row-gap",
    ];
    expect([...used].sort()).toEqual(sizing);
  });
  it("a box of its own is empty, absolute, larger than its control — on a control positioned for it", () => {
    const own = rules.filter((r) => r.selectors.some((s) => s.endsWith("::after")));
    expect(own.length).toBeGreaterThan(5);
    for (const b of sheet)
      for (const r of b.rules.filter((x) => own.includes(x))) {
        expect(r.decls.inset, r.selectors.join()).toMatch(/^(?:0|-\d+px)(?: (?:0|-\d+px)){0,3}$/); // outwards only
        expect(
          Object.values(reach(r.decls.inset)).some((v) => v > 0),
          r.selectors.join(),
        ).toBe(true);
        for (const s of r.selectors) expect(s, s).toMatch(/::after$/);
        // every rule makes its box whole: one that only moved the edges would hold no box once the other is gone
        expect(Object.keys(r.decls).sort(), r.selectors.join()).toEqual(["content", "inset", "position"]);
        expect(r.decls.content).toBe('""');
        expect(r.decls.position).toBe("absolute");
        for (const s of r.selectors) {
          const host = s.replace(/::after$/, "");
          const positioned = b.rules.some((x) => x.selectors.includes(host) && x.decls.position === "relative");
          expect(positioned, `${host} is positioned`).toBe(true);
        }
      }
  });
  it("padding taken back is taken back whole: the same lengths, negative, so nothing moves", () => {
    let back = 0;
    for (const axis of ["block", "inline"])
      for (const r of rules.filter((x) => `margin-${axis}` in x.decls)) {
        const pad = r.decls[`padding-${axis}`]!.split(" ");
        expect(r.decls[`margin-${axis}`], r.selectors.join()).toBe(pad.map((v) => `-${v}`).join(" "));
        back++;
      }
    expect(back).toBeGreaterThan(5);
    // and no margin of another kind anywhere; sideways padding only where it is taken back (it would move the line)
    expect(css).not.toMatch(/margin(?!-block|-inline)/);
    for (const r of rules.filter((x) => "padding-inline" in x.decls)) expect(r.decls).toHaveProperty("margin-inline");
  });
});

describe("the commit log's sha chips", () => {
  it("are a size down only where the pointer is exact (today.css)", () => {
    const fine = today.filter((b) => b.query === "@media not all and (pointer: coarse)");
    expect(fine).toHaveLength(1);
    const small = fine[0]!.rules.flatMap((r) => r.selectors);
    expect(small).toEqual(expect.arrayContaining([".td-log .sha-btn", ".td-log .copy", ".td-log .copy::before"]));
    // nowhere else: on a touch screen they keep reports.css's size
    const others = today.filter((b) => b !== fine[0]).flatMap((b) => b.rules.flatMap((r) => r.selectors));
    expect(others.length).toBeGreaterThan(50);
    for (const s of others) expect(s).not.toMatch(/\.td-log \.(?:sha-btn|copy)\b/);
  });
});
