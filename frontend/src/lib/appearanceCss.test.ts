// Settings → Appearance's stylesheet (card #752), read as written: every colour is a skin token (so Light, Dark and any
// skin file hold), nothing follows the system scheme, and the rules that keep the page inside a 390 px phone are
// there. No layout engine here: the rendered check is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/appearance.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");
// the declarations of every rule whose selector list has `sel` as a whole selector (media / container blocks included)
const rules = (sel: string): string => {
  const out: string[] = [];
  for (const m of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const sels = m[1]!.split(",").map((s) => s.trim().replace(/\s+/g, " "));
    if (sels.includes(sel)) out.push(m[2]!);
  }
  if (!out.length) throw new Error(`appearance.css has no rule for ${sel}`);
  return out.join("\n");
};

describe("appearance.css colours", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(10);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / shadow / font derivatives)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    // --pv-*: a preview's own colours, set inline from the skin it draws
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mat-blur|mono|pv-[a-z]+)$/;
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

describe("appearance.css layout", () => {
  it("every grid track may shrink: the page never scrolls sideways", () => {
    expect(rules(".ap > *")).toMatch(/min-width:\s*0;/);
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      const bare = m[1]!.replace(/minmax\([^()]*(?:\([^()]*\)[^()]*)*\)/g, "");
      expect(bare, m[0]).not.toMatch(/\dfr/);
    }
  });
  it("a phone keeps the history's time on one line and drops its age", () => {
    expect(rules(".ap-revs time")).toMatch(/white-space:\s*nowrap;/);
    expect(css).toMatch(
      /@media \(max-width: 640px\) \{[\s\S]*?\.ap-revs li \{\s*grid-template-columns: 3em minmax\(0, 1fr\) auto;[\s\S]*?\.ap-revs li > :last-child \{\s*display: none;/,
    );
  });
  it("the banner is one row: the dot on the text's first line, never alone on a phone's line (design m12)", () => {
    expect(rules(".flash.appearance-banner")).toMatch(/flex-wrap:\s*nowrap;/);
    expect(rules(".appearance-banner .dot")).toMatch(/flex:\s*none;/);
    expect(rules(".appearance-banner span")).toMatch(/min-width:\s*0;/);
  });
});
