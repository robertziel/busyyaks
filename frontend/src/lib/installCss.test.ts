// Settings → Install's stylesheet (card 777), read as written: every colour is a skin token (so Light, Dark and any
// skin file hold), nothing follows the system scheme, no grid track that cannot shrink. The rendered check is the
// card's QA.
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const raw = readFileSync(new URL("../styles/install.css", import.meta.url), "utf8");
const css = raw.replace(/\/\*[\s\S]*?\*\//g, "");
const skin = (name: string) => readFileSync(new URL(`../../../skins/${name}.yml`, import.meta.url), "utf8");

describe("install.css", () => {
  it("has no colour literal: no hex, no rgb()/hsl() of plain numbers, no named colour", () => {
    expect(css.match(/#[0-9a-fA-F]{3,8}\b/g)).toBeNull();
    expect(css.match(/\b(?:rgba?|hsla?|oklch|oklab)\(\s*[\d.]/g)).toBeNull();
    const colours = [...css.matchAll(/(?:^|[;{\s])(?:color|background|background-color|border-color):\s*([^;]+);/g)];
    expect(colours.length).toBeGreaterThan(4);
    for (const [, v] of colours) expect(v).toMatch(/var\(--|^inherit$|^transparent$/);
  });
  it("uses only tokens both base skins define (or app.css's -rgb / radius / font derivatives, waiting.css's bottom clearance)", () => {
    const [light, dark] = [skin("light"), skin("dark")];
    const derived = /^--(?:(?:ok|warn|bad|accent)-rgb|radius-[a-z-]+|shadow-[a-z-]+|mono|ww-clear|ww-raise)$/;
    const used = new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]!));
    expect(used.size).toBeGreaterThan(4);
    for (const tok of used) {
      if (derived.test(tok)) continue;
      expect(light, `skins/light.yml ${tok}`).toContain(`"${tok}":`);
      expect(dark, `skins/dark.yml ${tok}`).toContain(`"${tok}":`);
    }
  });
  it("never follows the system colour scheme (skins are [data-skin])", () => {
    expect(css).not.toMatch(/prefers-color-scheme/);
  });
  it("a phone gets the footer as the last block, not a bar over the rows", () => {
    expect(css).toMatch(/@media \(max-width: 560px\) \{[^@]*\.inst-foot \{\s*position: static;/);
  });
  it("every grid track may shrink, and a phone stacks a row", () => {
    for (const m of css.matchAll(/grid-template-columns:\s*([^;]+);/g)) {
      expect(m[1]!.replace(/minmax\([^()]*\)/g, ""), m[0]).not.toMatch(/\dfr/);
    }
    expect(css).toMatch(
      /@media \(max-width: 560px\) \{[^@]*\.inst-row,\s*\.inst-plan dl > div \{\s*grid-template-columns:\s*minmax\(0, 1fr\);/,
    );
  });
});
