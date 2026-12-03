// The PR preview's stylesheet (card 735), read as written: every colour is a skin token, nothing follows the system
// scheme, every grid track that takes the page's width may shrink. The rendered check is the card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const css = readFileSync(new URL("../styles/pr-preview.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");

describe("pr-preview.css", () => {
  it("has no colour literal and never follows the system colour scheme", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    expect(css).not.toMatch(/prefers-color-scheme/);
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(10);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^none$/);
  });
  it("uses only tokens both base skins define (or app.css: the -rgb, radius and font stacks)", () => {
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|mono|sans)$/;
    for (const token of new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!))) {
      if (derived.test(token)) continue;
      expect(skin("light"), `light ${token}`).toContain(`"${token}":`);
      expect(skin("dark"), `dark ${token}`).toContain(`"${token}":`);
    }
  });
  it("every flexible grid track may shrink: the page never scrolls sideways", () => {
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g))
      expect(m[1]!.replace(/minmax\([^()]*\)/g, ""), m[0]).not.toMatch(/\dfr/);
  });
  // the operator (card 735): a 140-character line whole where 10 px allows it, never under 10 px; the measured rendering
  // is the audit's (Playwright), these pin the rules it rests on
  it("the code is 10 px, 12 px where 146 characters of its own 12 px font fit, never another size", () => {
    const sizes = [...css.matchAll(/\.prv-row \{[^}]*?font-size:\s*([^;]+);/g)].map((m) => m[1]);
    expect(new Set(sizes)).toEqual(new Set(["10px", "12px"]));
    const gut = Number(/\.prv-row \{[^}]*grid-template-columns: (\d+)px 6ch max-content/.exec(css)![1]);
    // the step is in the lines' own ch (their font is the mono at 12 px): 146 glyphs + the "+" column + 8 px
    expect(css).toMatch(/\.prv-lines \{\s*font: 12px var\(--mono\);/);
    expect(css).toContain(`@container (min-width: calc(146ch + ${gut + 8}px)) {\n  .prv-row {\n    font-size: 12px;`);
    expect(css).toContain(
      `@container (min-width: calc(146ch + ${gut + 8}px)) and (max-width: calc(146ch + ${40 + 8}px))`,
    );
  });
  it("the file list folds below the width the component names", () => {
    const tsx = readFileSync(new URL("../components/PrPreview.tsx", import.meta.url), "utf8");
    const beside = Number(/FILES_BESIDE = (\d+)/.exec(tsx)![1]);
    expect(css).toContain(`@media (max-width: ${beside - 1}px)`);
  });
});
