// Agent usage's stylesheet, read as written: every colour is a skin token (so Light, Dark and any skin file
// hold), nothing follows the system scheme, no grid track that cannot shrink, and the phone rules are there. The rendered
// check is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { SWATCHES } from "./agentUsage";

const raw = readFileSync(new URL("../styles/agent-usage.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
const phone = css.match(/@container \(max-width: 860px\) \{([\s\S]*)\n\}/)?.[1] ?? "";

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
  it("the stacked layout follows the page column's width (a container query), not the viewport's", () => {
    expect(css).toMatch(/\.us \{[^}]*container-type: inline-size;/);
    expect(css).not.toMatch(/@media \(max-width/);
    expect(phone.length).toBeGreaterThan(500);
  });
  it("a chart bar never takes the legend square's size: the geometry is the rect's attributes", () => {
    expect(css).toMatch(/i\.us-sw \{[^}]*width: 0\.7rem;[^}]*height: 0\.7rem;/);
    expect(css).not.toMatch(/(^|[\s,}])\.us-sw\b/);
    expect(css).not.toMatch(/rect\.[\w-]+[^{]*\{[^}]*\b(?:width|height):/);
    const src = readFileSync(new URL("../routes/AgentUsage.tsx", import.meta.url), "utf8");
    expect(src).not.toMatch(/<rect[^>]*us-sw/);
    expect(src.match(/className=\{`us-seg [^`]*`\}/)?.[0]).toBeDefined();
  });
  it("the activity is two-line cells in a fixed layout, one header for each count, a row of about 50 px", () => {
    expect(css).toMatch(/\.us-feed \{\s*table-layout: fixed;/);
    expect(css).toMatch(/\.us-l1,\s*\.us-l2 \{[^}]*white-space: nowrap;/);
    expect(css).toMatch(/\.us-feed \.us-c-num \{\s*width: 3\.7rem;/);
    expect(css).toMatch(
      /\.us-type \.us-chip,\s*\.us-feed \.us-project \.us-l1,\s*\.us-feed \.us-project \.us-l2 \{[^}]*white-space: normal;/,
    );
    expect(css).toMatch(/\.us-feed \.us-c-model \{\s*width: 9rem;/);
    expect(css).toMatch(/\.us-feed thead th,\s*\.us-feed thead th\.num \{\s*white-space: normal;/);
  });
  it("a session's name is cut at its start: two workers of one project differ only at the end", () => {
    expect(css).toMatch(/\.us-sess-name \{[^}]*direction: rtl;[^}]*text-overflow: ellipsis;/);
    const src = readFileSync(new URL("../routes/AgentUsage.tsx", import.meta.url), "utf8");
    expect(src).toMatch(/us-sess-name[^>]*>\s*<bdi dir="ltr">/);
  });
  it("a phone: a card link and a group key are at least 44 x 44 px", () => {
    expect(phone).toMatch(/\.us-key \{[^}]*min-width: 44px;[^}]*min-height: 44px;/);
    expect(phone).toMatch(
      /\.us-feed \.us-project \.us-l2 a,[^{]*\.us-copy \{[^}]*min-width: 44px;[^}]*min-height: 44px;/,
    );
    expect(phone).toMatch(/\.us-feed \.us-project \.us-l2 a,[^{]*\{[^}]*justify-content: flex-start;/);
  });
  it("a phone: tiles 2 across, a group one dense line, an entry its counts two a line, the header row hidden", () => {
    expect(phone).toMatch(/\.us-tiles \{\s*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\);/);
    expect(phone).toMatch(/\.us-groups tr \{\s*display: grid;\s*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\);/);
    expect(phone).not.toMatch(/\.us-groups \.us-opt \{\s*display: none;/);
    expect(phone).not.toMatch(/\.us-groups \.us-share \{\s*display: none;/);
    expect(phone).toMatch(/"time type"\s*"project project"\s*"model model"\s*"out in"\s*"cr cw"\s*"msg tc"/);
    expect(phone).toMatch(/content: " " attr\(data-unit\)/);
    expect(phone).toMatch(/\.us-table thead \{\s*position: absolute;/);
    expect(phone).toMatch(/\.us-table th,\s*\.us-table td \{\s*display: block;/);
  });
  it("a phone: every button and field is at least 44 px tall", () => {
    expect(phone).toMatch(/\.us-seg-ctl button \{[^}]*min-height: 44px;/);
    expect(phone).toMatch(/\.us-bar-row \.btn,[^{]*\{\s*min-height: 44px;/);
    expect(phone).toMatch(/\.us-filters input,\s*\.us-field \.sel-btn \{\s*min-height: 44px;/);
    expect(phone).toMatch(/\.us-key \{[^}]*min-height: 44px;/);
  });
  it("the chart has a y axis and a time axis, the phone keeps only the first and last time label", () => {
    expect(css).toMatch(/\.us-yaxis \{[^}]*justify-content: space-between;/);
    expect(css).toMatch(/\.us-xaxis \{[^}]*position: relative;/);
    expect(phone).toMatch(/\.us-xaxis \.us-tick:not\(\.first, \.last\) \{\s*display: none;/);
  });
  it("the five group buttons scroll inside their own box on a phone, never the page", () => {
    expect(phone).toMatch(/\.us-seg-ctl \{[^}]*flex-wrap: nowrap;[^}]*overflow-x: auto;/);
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
