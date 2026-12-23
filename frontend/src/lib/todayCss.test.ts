// The Today page's stylesheet, read as written: every colour is a skin token (so Light, Dark and any
// skin file hold), nothing follows the system scheme, and the rules that keep the page inside a 390 px phone are
// there. No layout engine here: the rendered layout is checked in a browser.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/today.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
// the declarations of every rule whose selector list has `sel` as a whole selector (media / container blocks included)
const rules = (sel: string): string => {
  const out: string[] = [];
  for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const sels = m[1]!.split(",").map((s) => s.trim().replace(/\s+/g, " "));
    if (sels.includes(sel)) out.push(m[2]!);
  }
  if (!out.length) throw new Error(`today.css has no rule for ${sel}`);
  return out.join("\n");
};

describe("today.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(10);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / shadow / font derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mat-blur|t-small|w|m|depth)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(8);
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

describe("today.css layout", () => {
  it("a long error is two lines at rest and whole when opened: the clamp is on the paragraph, not on the box", () => {
    // a scan's error names every repo it could not read: unclamped it was 207px of text above the page on a phone
    const clamp = rules(".long-err > .err");
    expect(clamp).toMatch(/-webkit-line-clamp: 2;/);
    expect(clamp).toMatch(/display: -webkit-box;/);
    expect(clamp).toMatch(/overflow: hidden;/);
    expect(clamp).toMatch(/overflow-wrap: anywhere;/); // a path with no space in it wraps
    expect(clamp).toMatch(/min-width: 0;/);
    expect(clamp).not.toMatch(/padding/); // a clamped box paints its next line into its own padding
    expect(rules(".long-err.open > .err")).toMatch(/display: block;\s*overflow: visible;/);
    expect(rules(".long-err > .btn")).toMatch(/flex: none;/); // the button is never squeezed by the text
  });
  it("a pending chip may be narrower than its name: a long one is cut in its column, never past the card", () => {
    // alone on a line, a chip with an automatic minimum keeps its name's width: 169px in a 360px phone's 136px column
    const chip = rules(".td-chip");
    expect(chip).toMatch(/min-width: 0;/);
    expect(chip).toMatch(/white-space: nowrap;/);
    expect(rules(".td-chip span")).toMatch(/overflow: hidden;\s*text-overflow: ellipsis;/);
    expect(rules(".td-chips")).toMatch(/flex-wrap: wrap;[^}]*min-width: 0;/);
  });
  it("every grid child may shrink: the page never scrolls sideways", () => {
    expect(rules(".today > *")).toMatch(/min-width:\s*0;/);
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      // a bare `1fr` track has an automatic minimum (its content): only minmax(0, …) or fixed tracks
      expect(m[1]!.replace(/minmax\([^()]*(?:\([^()]*\)[^()]*)*\)/g, ""), m[0]).not.toMatch(/\dfr/);
    }
  });
  it("the year's figures keep inside their card: their column is as wide as its longest line, the graph gives way", () => {
    // a column of a set width (11rem) beside a graph that took the rest let "ALL AUTHORS 244612 · 239 repos" out of
    // the card by 26px at 1181px, and a longer language's line out of the page: the graph scales, a line does not
    const body = rules(".contrib.with-facts .contrib-body");
    expect(body).toMatch(/grid-template-columns: minmax\(0, 770px\) minmax\(max-content, 1fr\);/);
    // the width it had stays its least, for a language whose lines are shorter
    expect(rules(".td-facts")).toMatch(/min-width: 11rem;/);
    // and where the card is one column or two (no graph beside to give way) a line that has no room cuts its label,
    // never its figure
    const label = rules(".td-facts dt");
    expect(label).toMatch(/min-width: 0;/);
    expect(label).toMatch(/white-space: nowrap;/);
    expect(label).toMatch(/overflow: hidden;\s*text-overflow: ellipsis;/);
    const figure = rules(".td-facts dd");
    expect(figure).toMatch(/flex: none;/);
    expect(figure).toMatch(/white-space: nowrap;/);
    expect(figure).not.toMatch(/overflow/);
    expect(rules(".td-facts > div")).toMatch(/display: flex;[^}]*min-width: 0;/);
  });
  it("one line per commit, PR and 7-day repo: long text ends in an ellipsis", () => {
    for (const sel of [".td-log-s", ".td-log-repo", ".td-week a", ".td-chip span"]) {
      expect(rules(sel)).toMatch(/text-overflow:\s*ellipsis;/);
      expect(rules(sel)).toMatch(/overflow:\s*hidden;/);
    }
  });
});
