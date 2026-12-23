// Agent usage's stylesheet, read as written: every colour is a skin token (so Light, Dark and any skin file
// hold), nothing follows the system scheme, no grid track that cannot shrink, and the phone rules are there. The rendered
// check is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { SWATCHES } from "./agentUsage";

const raw = readFileSync(new URL("../styles/agent-usage.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
// what the block a line opens holds, cut at its own closing brace (rules stand under it: they are not a phone's)
function blockOf(sheet: string, head: string): string {
  const open = sheet.indexOf(`${head} {`);
  if (open < 0) throw new Error(`no ${head}`);
  let depth = 0;
  for (let i = open; i < sheet.length; i++) {
    if (sheet[i] === "{") depth++;
    if (sheet[i] === "}" && --depth === 0) return sheet.slice(open + head.length + 2, i);
  }
  throw new Error(`${head} is never closed`);
}
const phone = blockOf(css, "@container (max-width: 860px)");

describe("agent-usage.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [
      ...css.matchAll(/(?:^|[;{\s])(?:color|fill|stroke|background|background-color|border-color):\s*([^;]+);/g),
    ];
    expect(colours.length).toBeGreaterThan(20);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$|^none$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / shadow / font derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mono)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(8);
    for (const t of used) {
      if (derived.test(t)) continue;
      expect(light, `skins/light.yml ${t}`).toContain(`"${t}":`);
      expect(dark, `skins/dark.yml ${t}`).toContain(`"${t}":`);
    }
  });
  it("gives every chart swatch its own skin token", () => {
    const colour = (sw: string) =>
      css.match(new RegExp(`rect\\.sw-${sw},\\s*i\\.sw-${sw} \\{[^}]*?fill: (var\\(--[a-z-]+\\))`))?.[1];
    const used = [...SWATCHES, "other"].map(colour);
    expect(used.every(Boolean)).toBe(true);
    expect(new Set(used).size).toBe(SWATCHES.length + 1);
  });
  it("never follows the system colour scheme (skins are [data-skin])", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
});

describe("agent-usage.css layout", () => {
  it("every grid track may shrink: the page never scrolls sideways", () => {
    expect(css).toMatch(/\.us > \* \{\s*min-width: 0;/);
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      expect(m[1]!.replace(/minmax\([^()]*(?:\([^()]*\)[^()]*)*\)/g, ""), m[0]).not.toMatch(/\dfr/);
    }
  });
  it("the line under the title keeps its room before its figures: its sentence is laid out, not drawn", () => {
    // the dash takes no room of its own, the sentence under it all of its own — so the line is as tall as it will be
    expect(css).toMatch(/\.us-meta-none \{\s*position: absolute;\s*\}/);
    expect(css).toMatch(/\.us-meta-room \{\s*visibility: hidden;\s*\}/);
    expect(css).not.toMatch(/\.us-meta-room \{[^}]*display:/); // display: none would give the room back
  });
  it("the stacked layout follows the page column's width (a container query), not the viewport's", () => {
    expect(css).toMatch(/\.us \{[^}]*container-type: inline-size;/);
    expect(css).not.toMatch(/@media \(max-width/);
    expect(phone.length).toBeGreaterThan(500);
  });
  it("a chart bar never takes the legend square's size: the geometry is the rect's attributes", () => {
    expect(css).toMatch(/i\.us-sw \{[^}]*width: 0\.7rem;[^}]*height: 0\.7rem;/);
    expect(css).not.toMatch(/(^|[\s,}])\.us-sw\b/);
    expect(css).not.toMatch(/rect\.[\w-]+[^{]*\{[^}]*\b(?:width|height):/);
    const src = readFileSync(new URL("../components/usage/Chart.tsx", import.meta.url), "utf8");
    expect(src).not.toMatch(/<rect[^>]*us-sw/);
    expect(src.match(/className=\{`us-seg [^`]*`\}/)?.[0]).toBeDefined();
  });
  it("the activity is two-line cells in a fixed layout, one header for each count, a row of about 50 px", () => {
    expect(css).toMatch(/\.us-feed \{\s*table-layout: fixed;/);
    expect(css).toMatch(/\.us-l1,\s*\.us-l2 \{[^}]*white-space: nowrap;/);
    expect(css).toMatch(/\.us-feed \.us-c-num \{\s*width: 4rem;/);
    // a type's and a project's name wrap; the card line is one line, cut (the whole in its title)
    expect(css).toMatch(/\.us-type \.us-chip,\s*\.us-feed \.us-project \.us-l1 \{[^}]*white-space: normal;/);
    expect(css).toMatch(/\.us-feed \.us-project \.us-cardline,\s*\.us-clip \{[^}]*text-overflow: ellipsis;/);
    expect(css).toMatch(/\.us-feed \.us-c-project \{\s*width: clamp\(9\.8rem, calc\(100cqw - 52rem\), 14rem\);/);
    expect(css).toMatch(/\.us-feed \.us-c-model \{\s*width: 9rem;/);
    expect(css).toMatch(/\.us-feed thead th,\s*\.us-feed thead th\.num \{\s*white-space: normal;/);
  });
  it("a session's name is cut at its start: two workers of one project differ only at the end", () => {
    expect(css).toMatch(/\.us-sess-name \{[^}]*direction: rtl;[^}]*text-overflow: ellipsis;/);
    const src = readFileSync(new URL("../components/usage/Feed.tsx", import.meta.url), "utf8");
    expect(src).toMatch(/us-sess-name[^>]*>\s*<bdi dir="ltr">/);
  });
  it("a phone: a card link and a group key are at least 44 x 44 px", () => {
    expect(phone).toMatch(/\.us-key \{[^}]*min-width: 44px;[^}]*min-height: 44px;/);
    expect(phone).toMatch(
      /\.us-feed \.us-project \.us-l2 a,[^{]*\.us-copy \{[^}]*min-width: 44px;[^}]*min-height: 44px;/,
    );
    expect(phone).toMatch(/\.us-feed \.us-project \.us-l2 a,[^{]*\{[^}]*justify-content: flex-start;/);
  });
  it("a phone: nothing clips a 44 px hit area: not its cell, not its line", () => {
    // the session's line cut its copy button's box to the line's own 20 px: a touch was answered on 48 x 20.5 px
    const around = [
      ".us-feed th.us-type",
      ".us-feed td.us-project",
      ".us-feed .us-project .us-cardline",
      ".us-feed .us-type .us-sess",
    ];
    const CLOSES = /(?<![\w-])overflow(?:-[xy])?:(?!\s*visible\b)/;
    const every = [...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)].map((m) => ({
      at: m.index,
      selectors: m[1]!.split(",").map((s) => s.trim()),
      body: m[2]!.trim(),
    }));
    const start = css.indexOf(phone);
    const open = every.filter(
      (r) =>
        r.at >= start &&
        r.at < start + phone.length &&
        r.body === "overflow: visible;" &&
        around.every((s) => r.selectors.includes(s)),
    );
    expect(open).toHaveLength(1);
    // … and no rule after that one closes any of them again, in the phone's block or under it
    const closed = every.filter(
      (r) => r.at > open[0]!.at && r.selectors.some((s) => around.includes(s)) && CLOSES.test(r.body),
    );
    expect(closed.map((r) => r.selectors.join())).toEqual([]);
    // (a rule that says visible again closes nothing; any other value does)
    expect(["overflow: visible;", "overflow-x:visible", "text-overflow: clip"].filter((d) => CLOSES.test(d))).toEqual(
      [],
    );
    expect(["overflow: hidden;", "overflow-y: auto", "overflow:clip"].filter((d) => !CLOSES.test(d))).toEqual([]);
    // … and the session's name still cuts itself inside that line
    expect(css).toMatch(/\.us-sess-name \{[^}]*overflow: hidden;\s*text-overflow: ellipsis;/);
  });
  it("a phone: tiles 2 across, a group two lines, an entry its counts three a line, the header row hidden", () => {
    expect(phone).toMatch(/\.us-tiles \{\s*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\);/);
    expect(phone).toMatch(/\.us-groups tr \{\s*display: grid;\s*grid-template-columns: repeat\(3, minmax\(0, 1fr\)\);/);
    expect(phone).toMatch(/"name name name"\s*"out in share"\s*"cr cw ses"/);
    expect(phone).toMatch(/\[data-alt="messages"\] td\[data-area="messages"\],[^{]*\{[^}]*grid-area: in;/);
    expect(phone).not.toMatch(/\.us-groups \.us-opt \{\s*display: none;/);
    expect(phone).not.toMatch(/\.us-groups \.us-share \{\s*display: none;/);
    expect(phone).toMatch(
      /"time type type"\s*"project project project"\s*"model model model"\s*"out in cr"\s*"cw msg tc"/,
    );
    expect(phone).toMatch(/content: " " attr\(data-unit\)/);
    expect(phone).toMatch(/\.us-table thead \{\s*position: absolute;/);
    expect(phone).toMatch(/\.us-table th,\s*\.us-table td \{\s*display: block;/);
  });
  it("a phone: a long card title never widens the page, a count that does not fit beside its unit wraps, never cut", () => {
    expect(phone).toMatch(/\.us-groups th \{[^}]*min-width: 0;/);
    expect(phone).toMatch(/\.us-feed td\.num \{[^}]*white-space: normal;\s*overflow: visible;/);
    expect(phone).not.toMatch(/\.us-table\.us-groups td \{[^}]*(nowrap|hidden|ellipsis)/);
    expect(phone).toMatch(/\.us-key \{[^}]*margin-block: -10px;/);
    expect(phone).toMatch(/\.us-tiles:not\(\.us-minor\) \.us-tile:last-child \{\s*grid-column: 1 \/ -1;/);
    expect(phone).toMatch(/\.us-feed \.us-type \.us-chip \{\s*flex: none;/);
    expect(phone).toMatch(/\.us-actions > \.btn \{\s*flex: 1 1 0;/);
    expect(css).not.toMatch(/\.us-readout-item \{[^}]*white-space: nowrap;/);
  });
  it("a phone: every button and field is at least 44 px tall", () => {
    expect(phone).toMatch(/\.us-seg-ctl button \{[^}]*min-height: 44px;/);
    expect(phone).toMatch(/\.us-bar-row \.btn,[^{]*\{\s*min-height: 44px;/);
    expect(phone).toMatch(/\.us-regroup \.btn \{[^}]*min-height: 44px;/);
    expect(phone).toMatch(/\.us-filters input,\s*\.us-field \.sel-btn \{\s*min-height: 44px;/);
    expect(phone).toMatch(/\.us-key \{[^}]*min-height: 44px;/);
  });
  it("the chart has a y axis and a time axis, the phone keeps only the first and last time label", () => {
    expect(css).toMatch(/\.us-yaxis \{[^}]*justify-content: space-between;/);
    expect(css).toMatch(/\.us-xaxis \{[^}]*position: relative;/);
    expect(phone).toMatch(/\.us-xaxis \.us-tick:not\(\.first, \.last\) \{\s*display: none;/);
  });
  it("the six group buttons scroll inside their own box on a phone, never the page", () => {
    expect(phone).toMatch(/\.us-seg-ctl \{[^}]*flex-wrap: nowrap;[^}]*overflow-x: auto;/);
  });
  it("the group table is never wider than its card: a fixed layout, the name column cut", () => {
    expect(css).toMatch(/\.us-groups \{\s*table-layout: fixed;/);
  });
  it("a legend's and a readout's swatch stays on the line of its name", () => {
    expect(css).toMatch(/\.us-legend li,\s*\.us-readout-item \{\s*display: inline-flex;/);
  });
  it("a long name in the legend breaks instead of widening the page", () => {
    expect(css).toMatch(/\.us-legend li,\s*\.us-readout-item \{[^}]*overflow-wrap: anywhere;/);
  });
  it("a refused export takes its own line: nothing is under it", () => {
    expect(css).not.toMatch(/\.us-export-error \{[^}]*position: absolute;/);
  });
  it("an activity count is never cut on a desktop either", () => {
    expect(css).toMatch(/\.us-feed td\.num \{[^}]*white-space: normal;\s*overflow: visible;/);
  });
  it("the group table gives the name two lines and never cuts a session's id", () => {
    expect(css).toMatch(/\.us-groups \.us-clip \{[^}]*-webkit-line-clamp: 2;[^}]*white-space: normal;/);
    expect(css).toMatch(/\.us-tag \{\s*flex: none;\s*white-space: nowrap;/);
    expect(css).toMatch(/thead th\.num \{\s*width: 4\.8rem;/);
    expect(css).toMatch(/\.us-sharecol \{\s*width: 5\.8rem;/);
  });
  it("Group by stays level with Time window when the custom days open under it", () => {
    expect(css).toMatch(/\.us-bar-row \{[^}]*align-items: flex-start;/);
  });
  it("the card field has the dropdowns' fill and edge; the page leaves room under the last row", () => {
    expect(css).toMatch(/\.us-filters input \{[^}]*box-shadow: inset 0 0 0 0\.5px var\(--line-strong\);/);
    expect(css).toMatch(/\.us \{\s*padding-bottom: 4\.5rem;/);
  });
  it("a group name looks pressable: an underline, a row hover, a focus ring", () => {
    expect(css).toMatch(/\.us-key \{[^}]*text-decoration: underline dotted;/);
    expect(css).toMatch(/\.us-groups tbody tr:hover \{/);
    expect(css).toMatch(/\.us-key:focus-visible/);
  });
});
